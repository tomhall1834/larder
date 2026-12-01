import Foundation

/// Ways to narrow the ideas, from the chips on the Ideas screen.
enum IdeaFilter: String, CaseIterable, Identifiable, Sendable {
    case useItUp, quick, nothingToBuy

    var id: Self { self }

    var title: String {
        switch self {
        case .useItUp: "Use it up"
        case .quick: "Under 30 min"
        case .nothingToBuy: "Nothing to buy"
        }
    }

    /// The extra instruction sent to Claude.
    var instruction: String {
        switch self {
        case .useItUp: "Focus hard on the items that go off soonest."
        case .quick: "Every meal must take 30 minutes or less in total."
        case .nothingToBuy: "Every meal must use only the list and staples, with nothing to buy."
        }
    }
}

struct IdeasRequest: Sendable {
    var pantry: [PantryItem]
    var servings = 2
    var filters: Set<IdeaFilter> = [.useItUp]
    /// Titles already shown, so "More ideas" doesn't repeat them.
    var alreadySuggested: [String] = []
}

protocol MealIdeasService: Sendable {
    /// `onIdea` gets each meal as soon as it's ready (streaming, LARD-69); the result has them all.
    func ideas(for request: IdeasRequest,
               onIdea: @escaping @Sendable (Recipe) async -> Void) async throws(MealIdeasError) -> IdeasParseResult
}

enum MealIdeasError: Error, Equatable {
    case claude(ClaudeError)
    case unreadable

    var message: String {
        switch self {
        case .claude(.missingKey): "Add your Claude API key in Settings to get meal ideas."
        case .claude(let error): error.message
        case .unreadable: "Claude's ideas couldn't be read. Try again."
        }
    }
}

/// Builds the pantry list Claude sees, with short ids ("p1") it can refer back to.
enum IdeasPrompt {
    /// Enough for a well-stocked kitchen without sending a huge prompt.
    static let maxItems = 150

    static func pantryList(_ pantry: [PantryItem], now: Date = .now,
                           calendar: Calendar = .current) -> (text: String, ids: [String: UUID]) {
        var ids: [String: UUID] = [:]
        let lines = PantrySorting.sorted(pantry).prefix(maxItems).enumerated().map { index, item in
            let key = "p\(index + 1)"
            ids[key] = item.id
            var line = "[\(key)] \(item.name), \(item.quantityText), \(item.location.title.lowercased())"
            if let useBy = item.useBy {
                let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                                   to: calendar.startOfDay(for: useBy)).day ?? 0
                line += days < 0 ? ", past its use-by date" : ", use within \(days) day\(days == 1 ? "" : "s")"
            }
            return line
        }
        return (lines.joined(separator: "\n"), ids)
    }

    static func userMessage(_ request: IdeasRequest, pantryText: String) -> String {
        var parts = ["Food in the kitchen:\n" + (pantryText.isEmpty ? "(nothing)" : pantryText)]
        parts.append("Servings: \(request.servings)")
        let instructions = IdeaFilter.allCases.filter(request.filters.contains).map(\.instruction)
        if !instructions.isEmpty { parts.append(instructions.joined(separator: "\n")) }
        if !request.alreadySuggested.isEmpty {
            parts.append("Already suggested:\n" + request.alreadySuggested.map { "- \($0)" }.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }
}

/// Real ideas from Claude, with the prompt and schema in Services/Prompts.
/// Streams, with thinking off and the system prompt cached, so the first idea shows quickly (LARD-69).
struct ClaudeMealIdeasService: MealIdeasService {
    var client = ClaudeClient()
    var timings: IdeasTimingLog = .shared

    func ideas(for request: IdeasRequest,
               onIdea: @escaping @Sendable (Recipe) async -> Void) async throws(MealIdeasError) -> IdeasParseResult {
        guard let system = Prompts.text("meal-ideas"), let schema = Prompts.data("meal-ideas.schema", ext: "json") else {
            throw .claude(.badResponse)
        }
        let (pantryText, ids) = IdeasPrompt.pantryList(request.pantry)
        let message = IdeasPrompt.userMessage(request, pantryText: pantryText)
        let reader = StreamReaderBox(IdeasStreamReader(pantryIDs: ids, servings: request.servings))
        let started = ContinuousClock.now
        let firstIdea = FirstIdeaClock()

        let reply: ClaudeClient.StreamResult
        do {
            reply = try await client.streamJSONReply(.mealIdeas, system: system, text: message, schemaJSON: schema,
                                                     effort: "medium") { text in
                for recipe in await reader.read(text) {
                    await firstIdea.mark(ContinuousClock.now - started)
                    await onIdea(recipe)
                }
            }
        } catch {
            throw .claude(error)
        }
        // The last meal can finish in the final piece of text.
        for recipe in await reader.read(reply.text) {
            await firstIdea.mark(ContinuousClock.now - started)
            await onIdea(recipe)
        }
        // The whole reply must still be {"ideas": [...]}, as before.
        guard (try? IdeasParser.parse(reply.text, pantryIDs: ids, servings: request.servings)) != nil else {
            throw .unreadable
        }
        let result = await reader.result
        timings.add(IdeasTiming(at: .now, streamed: true, firstText: reply.firstText?.seconds,
                                firstIdea: await firstIdea.value?.seconds, total: reply.total.seconds,
                                inputTokens: reply.usage?.inputTokens, outputTokens: reply.usage?.outputTokens,
                                cacheReadTokens: reply.usage?.cacheReadInputTokens, ideas: result.ideas.count))
        return result
    }
}

/// The old way, kept for measuring before and after on a phone (DEBUG, `-LarderIdeasLegacy`):
/// one request with thinking on, no streaming, no caching.
struct LegacyMealIdeasService: MealIdeasService {
    var client = ClaudeClient()
    var timings: IdeasTimingLog = .shared

    func ideas(for request: IdeasRequest,
               onIdea: @escaping @Sendable (Recipe) async -> Void) async throws(MealIdeasError) -> IdeasParseResult {
        guard let system = Prompts.text("meal-ideas"), let schema = Prompts.data("meal-ideas.schema", ext: "json") else {
            throw .claude(.badResponse)
        }
        let (pantryText, ids) = IdeasPrompt.pantryList(request.pantry)
        let started = ContinuousClock.now
        let reply: String
        do {
            reply = try await client.jsonReply(.mealIdeas, system: system,
                                               text: IdeasPrompt.userMessage(request, pantryText: pantryText),
                                               schemaJSON: schema)
        } catch {
            throw .claude(error)
        }
        let total = (ContinuousClock.now - started).seconds
        do {
            let result = try IdeasParser.parse(reply, pantryIDs: ids, servings: request.servings)
            for recipe in result.ideas { await onIdea(recipe) }
            timings.add(IdeasTiming(at: .now, streamed: false, firstText: nil, firstIdea: total, total: total,
                                    inputTokens: nil, outputTokens: nil, cacheReadTokens: nil, ideas: result.ideas.count))
            return result
        } catch {
            throw .unreadable
        }
    }
}

private actor StreamReaderBox {
    private var reader: IdeasStreamReader
    init(_ reader: IdeasStreamReader) { self.reader = reader }
    func read(_ text: String) -> [Recipe] { reader.read(text) }
    var result: IdeasParseResult { IdeasParseResult(ideas: reader.ideas, skipped: reader.skipped) }
}

private actor FirstIdeaClock {
    private(set) var value: Duration?
    func mark(_ elapsed: Duration) { if value == nil { value = elapsed } }
}

extension Duration {
    var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}

/// One meal-ideas request, timed (LARD-69). Kept on the phone so before and after can be compared.
struct IdeasTiming: Codable, Sendable {
    let at: Date
    let streamed: Bool
    let firstText: Double?
    let firstIdea: Double?
    let total: Double
    let inputTokens: Int?
    let outputTokens: Int?
    let cacheReadTokens: Int?
    let ideas: Int
}

/// The last 20 timings, in UserDefaults on this phone (key `ideasTimings`).
final class IdeasTimingLog: Sendable {
    static let shared = IdeasTimingLog()
    private static let key = "ideasTimings"
    nonisolated(unsafe) private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func add(_ timing: IdeasTiming) {
        lock.withLock {
            var all = (defaults.data(forKey: Self.key)).flatMap { try? JSONDecoder().decode([IdeasTiming].self, from: $0) } ?? []
            all = Array((all + [timing]).suffix(20))
            if let data = try? JSONEncoder().encode(all) { defaults.set(data, forKey: Self.key) }
        }
    }
}

/// Canned ideas for previews and the simulator (`-LarderFixtures` or `-LarderIdeasFixture`).
/// Pantry ids are null, so ingredients match the pantry by name.
struct FixtureMealIdeasService: MealIdeasService {
    static let reply = """
    {"ideas":[
      {"title":"Chicken, leek & mushroom pie","minutes":45,"kcal_per_serving":650,"servings":2,
       "ingredients":[
         {"name":"Chicken thighs","quantity":4,"unit":"count","pantry_id":null,"staple":false},
         {"name":"Leeks","quantity":2,"unit":"count","pantry_id":null,"staple":false},
         {"name":"Mushrooms","quantity":200,"unit":"g","pantry_id":null,"staple":false},
         {"name":"Double cream","quantity":150,"unit":"ml","pantry_id":null,"staple":false},
         {"name":"Butter","quantity":20,"unit":"g","pantry_id":null,"staple":false},
         {"name":"Puff pastry","quantity":1,"unit":"sheet","pantry_id":null,"staple":false},
         {"name":"Salt and pepper","quantity":null,"unit":"pinch","pantry_id":null,"staple":true}],
       "method":["Brown the chicken in the butter, then set it aside.","Soften the leeks and mushrooms for 8 minutes.","Return the chicken, add the cream and season.","Tip into a dish, top with the pastry and bake at 200°C for 25 minutes."]},
      {"title":"Spinach & cheddar frittata","minutes":20,"kcal_per_serving":420,"servings":2,
       "ingredients":[
         {"name":"Eggs","quantity":6,"unit":"count","pantry_id":null,"staple":false},
         {"name":"Spinach","quantity":1,"unit":"pack","pantry_id":null,"staple":false},
         {"name":"Cheddar","quantity":80,"unit":"g","pantry_id":null,"staple":false},
         {"name":"Olive oil","quantity":1,"unit":"tbsp","pantry_id":null,"staple":true}],
       "method":["Wilt the spinach in a little oil in an ovenproof pan.","Beat the eggs with most of the cheddar and season.","Pour over the spinach and cook gently for 5 minutes.","Scatter the rest of the cheese on top and grill until set."]},
      {"title":"Creamy chicken & spinach pasta","minutes":25,"kcal_per_serving":720,"servings":2,
       "ingredients":[
         {"name":"Chicken thighs","quantity":2,"unit":"count","pantry_id":null,"staple":false},
         {"name":"Spinach","quantity":0.5,"unit":"pack","pantry_id":null,"staple":false},
         {"name":"Double cream","quantity":100,"unit":"ml","pantry_id":null,"staple":false},
         {"name":"Penne","quantity":200,"unit":"g","pantry_id":null,"staple":false},
         {"name":"Parmesan","quantity":30,"unit":"g","pantry_id":null,"staple":false}],
       "method":["Cook the pasta.","Fry the chicken, sliced, until cooked through.","Add the cream and spinach and stir until wilted.","Toss with the pasta and parmesan."]}
    ]}
    """

    /// Time before each idea arrives, as if streaming.
    var delay: Duration = .seconds(1)

    func ideas(for request: IdeasRequest,
               onIdea: @escaping @Sendable (Recipe) async -> Void) async throws(MealIdeasError) -> IdeasParseResult {
        do {
            var result = try IdeasParser.parse(Self.reply, pantryIDs: [:], servings: request.servings)
            // "More ideas" in the simulator: give fresh ids so the list grows visibly.
            if !request.alreadySuggested.isEmpty {
                result.ideas = result.ideas.map { var copy = $0; copy.id = UUID(); copy.title += " (again)"; return copy }
            }
            for recipe in result.ideas {
                try? await Task.sleep(for: delay)
                await onIdea(recipe)
            }
            return result
        } catch {
            throw .unreadable
        }
    }
}
