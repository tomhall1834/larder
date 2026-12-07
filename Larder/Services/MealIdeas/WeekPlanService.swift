import Foundation

/// One request for a whole week (LARD-83), so Claude can use what's in first, share what's bought
/// between days, and plan leftover and repeated lunches.
struct WeekPlanRequest: Sendable {
    struct Meal: Sendable {
        var key: DraftKey
        /// Nil for a meal Claude should fill.
        var chosen: String? = nil
        /// What an already chosen meal needs buying, so new meals can share it.
        var buys: [String] = []
    }

    var pantry: [PantryItem]
    var servings = 2
    var meals: [Meal]
    var alreadySuggested: [String] = []
    var guide = WeekGuide()
    /// "Cook from what's in" (LARD-95).
    var fromStock = false

    var gaps: [DraftKey] { meals.filter { $0.chosen == nil }.map(\.key) }
}

/// One piece of Claude's week, as it arrives.
enum PlannedMeal: Sendable {
    /// A new meal, for `key` if given, otherwise for any open meal in the slot.
    case meal(Recipe, slot: MealSlot, key: DraftKey?)
    case same(DraftKey, as: DraftKey)
    case leftovers(DraftKey, of: DraftKey)
}

extension MealIdeasService {
    /// A week made from ordinary idea requests, one per meal type. Used by fixtures and tests;
    /// the real service plans the week in one call.
    func week(for request: WeekPlanRequest,
              onMeal: @escaping @Sendable (PlannedMeal) async -> Void) async throws(MealIdeasError) {
        try await ideasWeek(for: request, onMeal: onMeal)
    }

    func ideasWeek(for request: WeekPlanRequest,
                   onMeal: @escaping @Sendable (PlannedMeal) async -> Void) async throws(MealIdeasError) {
        let bySlot = Dictionary(grouping: request.gaps, by: \.slot)
        let requests = bySlot.keys.sorted().map { slot in
            (slot, IdeasRequest(pantry: request.pantry, servings: request.servings, filters: [.useItUp],
                                alreadySuggested: request.alreadySuggested + request.meals.compactMap(\.chosen),
                                count: bySlot[slot]!.count, sharedWeek: true,
                                meal: slot.mealType, guide: request.guide))
        }
        var failure: MealIdeasError?
        await withTaskGroup(of: MealIdeasError?.self) { group in
            for (slot, ideasRequest) in requests {
                group.addTask {
                    do throws(MealIdeasError) {
                        let result = try await ideas(for: ideasRequest) { await onMeal(.meal($0, slot: slot, key: nil)) }
                        for idea in result.ideas { await onMeal(.meal(idea, slot: slot, key: nil)) }
                        return nil
                    } catch {
                        return error
                    }
                }
            }
            for await error in group { failure = failure ?? error }
        }
        if let failure { throw failure }
    }
}

enum WeekPlanPrompt {
    /// LARD-95: replaces "then plan the other meals as a proper week" when cooking from what's in.
    static let fromStockRules = """
    Cook from what's in: this week, build every meal to fill from the food in the kitchen.
    - Each meal may need at most \(StockPlanner.maxBuy) things bought, and should use at least two kitchen items.
    - Go by the amounts listed. Across all the meals, never use more of an item than there is.
    - When the food runs out, stop. Leave the remaining meals out of your reply rather than planning meals that need a big shop. Fewer meals is the right answer.
    """

    /// "m1", "m2"… in eating order.
    static func ids(_ meals: [WeekPlanRequest.Meal]) -> [String: DraftKey] {
        Dictionary(uniqueKeysWithValues: meals.sorted { $0.key < $1.key }.enumerated().map { ("m\($0.offset + 1)", $0.element.key) })
    }

    static func userMessage(_ request: WeekPlanRequest, pantryText: String, calendar: Calendar = .current) -> String {
        var parts = ["Food in the kitchen:\n" + (pantryText.isEmpty ? "(nothing)" : pantryText)]
        let style = Date.FormatStyle(locale: Locale(identifier: "en_GB"), calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.wide).day().month(.wide)
        let lines = request.meals.sorted { $0.key < $1.key }.enumerated().map { index, meal in
            var line = "m\(index + 1): \(meal.key.day.formatted(style)), \(meal.key.slot.singular): "
            if let chosen = meal.chosen {
                line += "already chosen: \(chosen)"
                if !meal.buys.isEmpty { line += " (buying: \(meal.buys.joined(separator: ", ")))" }
            } else {
                line += "to fill"
            }
            return line
        }
        parts.append("The week's meals:\n" + lines.joined(separator: "\n"))
        if request.fromStock { parts.append(fromStockRules) }
        if !request.guide.isEmpty { parts.append(request.guide.promptLines.joined(separator: "\n")) }
        parts.append("Servings: \(request.servings)")
        if !request.alreadySuggested.isEmpty {
            parts.append("Already suggested:\n" + request.alreadySuggested.map { "- \($0)" }.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }
}

/// Turns Claude's week, whole or still streaming, into planned meals, once each. Every field is
/// checked: unknown meal ids and unusable meals are dropped.
struct WeekPlanReader {
    let mealIDs: [String: DraftKey]
    let gaps: Set<DraftKey>
    let pantryIDs: [String: UUID]
    let servings: Int
    private var seen = 0

    init(mealIDs: [String: DraftKey], gaps: Set<DraftKey>, pantryIDs: [String: UUID], servings: Int) {
        self.mealIDs = mealIDs
        self.gaps = gaps
        self.pantryIDs = pantryIDs
        self.servings = servings
    }

    mutating func read(_ text: String) -> [PlannedMeal] {
        let objects = IdeasStream.completeIdeaObjects(in: text)
        guard objects.count > seen else { return [] }
        let fresh = objects[seen...].compactMap { meal(String($0)) }
        seen = objects.count
        return fresh
    }

    private func meal(_ object: String) -> PlannedMeal? {
        guard let data = object.data(using: .utf8),
              let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let key = id(fields["id"]), gaps.contains(key) else { return nil }
        if let dinner = id(fields["leftovers_of"]) { return .leftovers(key, of: dinner) }
        if let earlier = id(fields["same_as"]) { return .same(key, as: earlier) }
        guard let recipe = try? IdeasParser.parse("{\"ideas\":[\(object)]}", pantryIDs: pantryIDs, servings: servings).ideas.first
        else { return nil }
        return .meal(recipe, slot: key.slot, key: key)
    }

    private func id(_ value: Any?) -> DraftKey? {
        (value as? String).flatMap { mealIDs[$0.trimmingCharacters(in: .whitespaces)] }
    }
}

extension ClaudeMealIdeasService {
    func week(for request: WeekPlanRequest,
              onMeal: @escaping @Sendable (PlannedMeal) async -> Void) async throws(MealIdeasError) {
        guard let system = Prompts.text("week-plan"), let schema = Prompts.data("week-plan.schema", ext: "json") else {
            throw .claude(.badResponse)
        }
        let (pantryText, pantryIDs) = IdeasPrompt.pantryList(request.pantry)
        let message = WeekPlanPrompt.userMessage(request, pantryText: pantryText)
        let reader = WeekReaderBox(WeekPlanReader(mealIDs: WeekPlanPrompt.ids(request.meals), gaps: Set(request.gaps),
                                                  pantryIDs: pantryIDs, servings: request.servings))
        let reply: ClaudeClient.StreamResult
        do {
            reply = try await client.streamJSONReply(.weekPlan, system: system, text: message, schemaJSON: schema,
                                                     effort: "medium", maxTokens: 8_000) { text in
                for meal in await reader.read(text) { await onMeal(meal) }
            }
        } catch {
            throw .claude(error)
        }
        for meal in await reader.read(reply.text) { await onMeal(meal) }
        // The whole reply must still be {"ideas": [...]}.
        guard let data = JSONText.stripCodeFence(reply.text).data(using: .utf8),
              ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["ideas"] is [Any]
        else { throw .unreadable }
        timings.add(IdeasTiming(at: .now, streamed: true, kind: "week", firstText: reply.firstText?.seconds,
                                firstIdea: nil, total: reply.total.seconds,
                                inputTokens: reply.usage?.inputTokens, outputTokens: reply.usage?.outputTokens,
                                cacheReadTokens: reply.usage?.cacheReadInputTokens, ideas: request.gaps.count))
    }
}

private actor WeekReaderBox {
    private var reader: WeekPlanReader
    init(_ reader: WeekPlanReader) { self.reader = reader }
    func read(_ text: String) -> [PlannedMeal] { reader.read(text) }
}
