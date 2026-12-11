import Foundation

/// What to ask Claude for the ideas list (Tommy, 11/12).
struct PlanIdeasRequest: Sendable {
    struct Meal: Equatable, Sendable {
        var slot: MealSlot
        /// Meals of this kind to fill.
        var count: Int
        var style: CookStyle
        /// A mix: exactly this many meal-prep ideas. Nil lets Claude choose.
        var prepBatches: Int?
        var ideas: Int
    }

    var pantry: [PantryItem]
    var days: [Date]
    var servings: Int
    var meals: [Meal]
    var guide: WeekGuide
    /// "More ideas" with something in mind, e.g. "something with salmon".
    var wish: String? = nil
    var alreadySuggested: [String] = []
    var notLiked: [String] = []
}

/// What to ask Claude for "Plan for me".
struct PlanArrangeRequest: Sendable {
    var keys: [DraftKey]
    /// Titles already in the plan on these meals, so Claude doesn't move or repeat them.
    var planned: [DraftKey: String]
    var board: PlanBoard
    var ideas: [PlanIdea]
    var note: String
    /// People in the household: a dinner takes one portion each, a lunch one.
    var servings = 2
}

protocol PlanIdeasService: Sendable {
    func ideas(for request: PlanIdeasRequest) async throws(MealIdeasError) -> [PlanIdea]
    /// The board with Claude's placements added. Meals already on it stay.
    func arrange(_ request: PlanArrangeRequest) async throws(MealIdeasError) -> PlanBoard
}

/// The messages to Claude and the checks on what comes back. Pure, so it's tested.
enum PlanIdeasPrompt {
    static func ideasMessage(_ request: PlanIdeasRequest, pantryText: String, calendar: Calendar = .current) -> String {
        var parts = ["Food in the kitchen:\n" + (pantryText.isEmpty ? "(nothing)" : pantryText)]
        let style = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide)
        if let first = request.days.first, let last = request.days.last {
            parts.append("The plan: \(request.days.count) day\(request.days.count == 1 ? "" : "s"), \(first.formatted(style)) to \(last.formatted(style)).")
        }
        parts.append("Household: \(request.servings) \(request.servings == 1 ? "person" : "people"). Lunch is for one person.")
        let lines = request.meals.filter { $0.ideas > 0 }.map { meal -> String in
            var line = "- \(meal.slot.rawValue): \(meal.count) to fill. "
            switch meal.style {
            case .individual: line += "Individual meals."
            case .prep: line += "Meal prep."
            case .mix:
                line += meal.prepBatches.map { "Mix: exactly \($0) meal-prep idea\($0 == 1 ? "" : "s"), the rest individual." }
                    ?? "Mix of meal prep and individual meals; you choose the balance."
            }
            return line + " Ideas wanted: \(meal.ideas)."
        }
        parts.append("Meals:\n" + lines.joined(separator: "\n"))
        if let wish = request.wish?.trimmingCharacters(in: .whitespacesAndNewlines), !wish.isEmpty {
            parts.append("For these ideas they asked for: \"\(wish.prefix(IdeasPrompt.maxAskLength))\". Every idea must fit it.")
        }
        if !request.guide.isEmpty { parts.append(request.guide.promptLines.joined(separator: "\n")) }
        if !request.notLiked.isEmpty {
            parts.append("Not liked, so never suggest these or close variations:\n" + request.notLiked.map { "- \($0)" }.joined(separator: "\n"))
        }
        if !request.alreadySuggested.isEmpty {
            parts.append("Already suggested:\n" + request.alreadySuggested.map { "- \($0)" }.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }

    /// Checks every idea: a bad one is skipped, one for a meal not asked for is dropped, anything to
    /// avoid or seen already is dropped, and each meal gets at most what was asked for plus two.
    static func parseIdeas(_ text: String, request: PlanIdeasRequest, pantryIDs: [String: UUID]) throws(IdeasParseError) -> [PlanIdea] {
        guard let data = JSONText.stripCodeFence(text).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { throw .notJSON }
        guard let entries = object["ideas"] as? [Any] else { throw .missingIdeas }
        var seen = Set((request.alreadySuggested + request.notLiked).map(WeekDrafter.key))
        var counts: [MealSlot: Int] = [:]
        let wanted = Dictionary(request.meals.map { ($0.slot, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [PlanIdea] = []
        for entry in entries {
            guard let fields = entry as? [String: Any],
                  let slot = (fields["meal"] as? String).flatMap(MealSlot.init(rawValue:)),
                  let meal = wanted[slot], counts[slot, default: 0] < meal.ideas + 2,
                  var recipe = IdeasParser.recipe(from: fields, pantryIDs: pantryIDs,
                                                  servings: MealServings.servings(for: slot, household: request.servings)),
                  seen.insert(WeekDrafter.key(recipe.title)).inserted,
                  !request.guide.avoids(recipe, pantry: request.pantry)
            else { continue }
            recipe.mealTypes = [slot.mealType]
            var prep = (fields["prep"] as? Bool) ?? false
            if meal.style == .individual { prep = false }
            if meal.style == .prep { prep = true }
            let portions = prep ? min(max(IdeasParser.integer(fields["portions"], in: 1...1_000) ?? 6, 2), PlanIdea.maxPortions) : 1
            counts[slot, default: 0] += 1
            result.append(PlanIdea(recipe: recipe, slot: slot, prep: prep, portions: portions))
        }
        return result
    }

    /// The meals with short ids (s1…) and the ideas (i1…), for "Plan for me".
    static func arrangeMessage(_ request: PlanArrangeRequest, calendar: Calendar = .current) -> (text: String, slots: [String: DraftKey], ideas: [String: UUID]) {
        var slotIDs: [String: DraftKey] = [:]
        var ideaIDs: [String: UUID] = [:]
        var ideaKey: [UUID: String] = [:]
        let kept = request.ideas.filter(\.kept)
        let ideaLines = kept.enumerated().map { index, idea -> String in
            let id = "i\(index + 1)"
            ideaIDs[id] = idea.id
            ideaKey[idea.id] = id
            var line = "[\(id)] \(idea.recipe.title) · \(idea.slot.rawValue)"
            if let minutes = idea.recipe.minutes { line += " · \(minutes) min" }
            line += idea.prep ? " · meal prep, makes \(idea.portions) portions" : " · individual"
            return line
        }
        let style = Date.FormatStyle.dateTime.weekday(.wide).day().month(.abbreviated)
        let slotLines = request.keys.enumerated().compactMap { index, key -> String? in
            guard !request.board.skipped.contains(key) else { return nil }
            let id = "s\(index + 1)"
            slotIDs[id] = key
            var line = "[\(id)] \(key.day.formatted(style)) · \(key.slot.rawValue) · "
            if let placement = request.board.placements[key] {
                let title = kept.first { $0.id == placement.idea }?.recipe.title ?? "a meal"
                line += "has \(ideaKey[placement.idea].map { "\($0) " } ?? "")\(title)" + (placement.fromEarlier ? " (from earlier)" : "")
            } else if let planned = request.planned[key] {
                line += "already planned: \(planned)"
            } else {
                line += "empty"
            }
            return line
        }
        let household = "Household: \(request.servings) \(request.servings == 1 ? "person" : "people"). A dinner or breakfast takes one portion per person; a lunch takes one portion."
        var parts = [household, "Meals:\n" + slotLines.joined(separator: "\n"), "Ideas:\n" + ideaLines.joined(separator: "\n")]
        let note = request.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { parts.append("In their own words: \"\(note.prefix(WeekGuide.maxNote))\"") }
        return (parts.joined(separator: "\n\n"), slotIDs, ideaIDs)
    }

    /// Claude's placements on the board: only empty meals, only kept ideas of the right kind, a
    /// batch no bigger than its portions, and "from earlier" only after the idea's first meal.
    static func parseArrangement(_ text: String, request: PlanArrangeRequest, slots: [String: DraftKey],
                                 ideas: [String: UUID]) throws(IdeasParseError) -> PlanBoard {
        guard let data = JSONText.stripCodeFence(text).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { throw .notJSON }
        guard let entries = object["placements"] as? [Any] else { throw .missingIdeas }
        let byID = Dictionary(request.ideas.filter(\.kept).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var proposed: [(key: DraftKey, idea: PlanIdea, fromEarlier: Bool)] = []
        for entry in entries {
            guard let fields = entry as? [String: Any],
                  let key = (fields["slot"] as? String).flatMap({ slots[$0.trimmingCharacters(in: .whitespaces)] }),
                  let idea = (fields["idea"] as? String).flatMap({ ideas[$0.trimmingCharacters(in: .whitespaces)] }).flatMap({ byID[$0] }),
                  request.board.placements[key] == nil, request.planned[key] == nil, !request.board.skipped.contains(key),
                  !proposed.contains(where: { $0.key == key })
            else { continue }
            let fromEarlier = (fields["from_earlier"] as? Bool) ?? false
            // On another kind of meal only as something eaten from an earlier cook: last night's
            // dinner as lunch, or spare portions of a batch.
            guard idea.slot == key.slot || fromEarlier else { continue }
            proposed.append((key, idea, fromEarlier))
        }
        var board = request.board
        for item in proposed.sorted(by: { $0.key < $1.key }) {
            let eatenFrom = board.placements.filter { $0.value.idea == item.idea.id && $0.key < item.key }
            var fromEarlier = false
            if item.idea.prep, item.fromEarlier || item.idea.slot != item.key.slot {
                // Spare portions of a batch already cooked, while there are enough.
                guard let cook = eatenFrom.filter({ !$0.value.fromEarlier }).map(\.key).max(),
                      (board.portionsLeft(item.idea, household: request.servings) ?? 0) >= MealServings.servings(for: item.key.slot, household: request.servings),
                      cook < item.key
                else {
                    guard item.idea.slot == item.key.slot else { continue }
                    board.skipped.remove(item.key)
                    board.placements[item.key] = Placement(idea: item.idea.id)
                    continue
                }
                fromEarlier = true
            } else if item.idea.slot != item.key.slot {
                // Leftovers: only the next day's lunch, from a dinner cooked there, once.
                guard let previous = Calendar.current.date(byAdding: .day, value: -1, to: item.key.day),
                      let dinner = board.placements[DraftKey(day: Calendar.current.startOfDay(for: previous), slot: .dinner)],
                      dinner.idea == item.idea.id, !dinner.fromEarlier, !item.idea.prep,
                      !board.placements.contains(where: { $0.key.slot == .lunch && $0.value.idea == item.idea.id })
                else { continue }
                fromEarlier = true
            }
            board.skipped.remove(item.key)
            board.placements[item.key] = Placement(idea: item.idea.id, fromEarlier: fromEarlier)
        }
        board.tidy()
        return board
    }
}

/// Claude for the ideas list and "Plan for me", streamed so long replies don't time out.
struct ClaudePlanIdeasService: PlanIdeasService {
    var client = ClaudeClient()

    func ideas(for request: PlanIdeasRequest) async throws(MealIdeasError) -> [PlanIdea] {
        guard let system = Prompts.text("plan-ideas"), let schema = Prompts.data("plan-ideas.schema", ext: "json") else {
            throw .claude(.badResponse)
        }
        let (pantryText, ids) = IdeasPrompt.pantryList(request.pantry)
        let message = PlanIdeasPrompt.ideasMessage(request, pantryText: pantryText)
        let total = request.meals.reduce(0) { $0 + $1.ideas }
        let reply: ClaudeClient.StreamResult
        do {
            reply = try await client.streamJSONReply(.weekPlan, system: system, text: message, schemaJSON: schema,
                                                     effort: "low", maxTokens: min(16_000, 1_500 + total * 220)) { _ in }
        } catch {
            throw .claude(error)
        }
        do {
            return try PlanIdeasPrompt.parseIdeas(reply.text, request: request, pantryIDs: ids)
        } catch {
            throw .unreadable
        }
    }

    func arrange(_ request: PlanArrangeRequest) async throws(MealIdeasError) -> PlanBoard {
        guard let system = Prompts.text("plan-arrange"), let schema = Prompts.data("plan-arrange.schema", ext: "json") else {
            throw .claude(.badResponse)
        }
        let (message, slots, ideas) = PlanIdeasPrompt.arrangeMessage(request)
        let reply: ClaudeClient.StreamResult
        do {
            reply = try await client.streamJSONReply(.weekPlan, system: system, text: message, schemaJSON: schema,
                                                     effort: "low", maxTokens: 1_000 + slots.count * 60) { _ in }
        } catch {
            throw .claude(error)
        }
        do {
            return try PlanIdeasPrompt.parseArrangement(reply.text, request: request, slots: slots, ideas: ideas)
        } catch {
            throw .unreadable
        }
    }
}

/// Canned ideas for previews and the simulator (`-LarderFixtures` or `-LarderIdeasFixture`).
struct FixturePlanIdeasService: PlanIdeasService {
    var delay: Duration = .milliseconds(600)

    static let titles: [MealSlot: [(String, Int, Int)]] = [
        .dinner: [("Chicken, leek & mushroom pie", 45, 650), ("Creamy chicken & spinach pasta", 25, 720),
                  ("Beef chilli", 50, 610), ("Salmon traybake", 30, 540), ("Thai green curry", 35, 590),
                  ("Sausage & bean casserole", 45, 680), ("Halloumi fajitas", 25, 640), ("Lentil dal", 40, 480)],
        .lunch: [("Chicken pesto wrap", 10, 480), ("Tomato soup & toast", 15, 390), ("Tuna jacket potato", 15, 520),
                 ("Greek salad", 10, 410), ("Chickpea & feta grain bowl", 20, 530)],
        .breakfast: [("Overnight oats", 5, 380), ("Eggs on toast", 10, 410), ("Yoghurt, berries & granola", 5, 350),
                     ("Banana porridge", 10, 360)],
    ]

    func ideas(for request: PlanIdeasRequest) async throws(MealIdeasError) -> [PlanIdea] {
        try? await Task.sleep(for: delay)
        let taken = Set(request.alreadySuggested.map(WeekDrafter.key))
        var result: [PlanIdea] = []
        for meal in request.meals where meal.ideas > 0 {
            let pool = Self.titles[meal.slot] ?? []
            var round = 0
            var added = 0
            while added < meal.ideas, round < 10 {
                for (base, minutes, kcal) in pool where added < meal.ideas {
                    var title = round == 0 ? base : "\(base) · take \(round + 1)"
                    if let wish = request.wish, !wish.isEmpty { title += " · \(wish)" }
                    guard !taken.contains(WeekDrafter.key(title)), !result.contains(where: { $0.recipe.title == title }) else { continue }
                    let prep = meal.style == .prep || (meal.style == .mix && added < (meal.prepBatches ?? 1))
                    var recipe = Recipe(title: title, minutes: minutes, kcalPerServing: kcal,
                                        servings: MealServings.servings(for: meal.slot, household: request.servings),
                                        ingredients: [], method: [])
                    recipe.pitch = prep ? "Keeps well for a few days." : "Quick and easy."
                    recipe.usesPantryIDs = []
                    recipe.toBuy = []
                    recipe.mealTypes = [meal.slot.mealType]
                    result.append(PlanIdea(recipe: recipe, slot: meal.slot, prep: prep, portions: prep ? 6 : 1))
                    added += 1
                }
                round += 1
            }
        }
        return result
    }

    func arrange(_ request: PlanArrangeRequest) async throws(MealIdeasError) -> PlanBoard {
        try? await Task.sleep(for: delay)
        let open = request.keys.filter { request.planned[$0] == nil }
        return PlanArranger.arrange(request.board, ideas: request.ideas, open: open, household: request.servings)
    }
}
