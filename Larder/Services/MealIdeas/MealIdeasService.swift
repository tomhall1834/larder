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
    /// Meals the household gave a thumbs down (LARD-75): never suggested.
    var avoid: [String] = []
    /// How many meals to ask for: 3 on the Ideas screen, the gaps in "Plan my week" (LARD-74).
    var count = 3
    /// The meals are for different days of one week and share the pantry (LARD-76), so Claude
    /// spreads the stock instead of putting the same items in every meal.
    var sharedWeek = false
    /// A meal asked for by name (LARD-78), e.g. "sourdough bread": options for that dish,
    /// not ideas from the pantry.
    var ask: String? = nil
    /// Which meal the ideas are for (LARD-79). Dinner when not given.
    var meal: MealType = .dinner
    /// What to use, avoid and aim for this week (LARD-79), for "Plan my week".
    var guide: WeekGuide? = nil
    /// What they typed when swapping a meal (LARD-89), e.g. "something with salmon" or "a curry".
    /// Every idea must fit it; it beats the pantry-first rule and the week's guide.
    var wish: String? = nil
}

protocol MealIdeasService: Sendable {
    /// `onIdea` gets each meal as soon as it's ready (streaming, LARD-69); the result has them all.
    func ideas(for request: IdeasRequest,
               onIdea: @escaping @Sendable (Recipe) async -> Void) async throws(MealIdeasError) -> IdeasParseResult
    /// A whole week for "Plan my week" (LARD-83).
    func week(for request: WeekPlanRequest,
              onMeal: @escaping @Sendable (PlannedMeal) async -> Void) async throws(MealIdeasError)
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
        // Staples are left out: Claude assumes salt, oil and spices anyway (LARD-140). So are
        // leftovers and batch portions: they're meals already, not ingredients (Tommy, 14/12).
        let lines = PantrySorting.sorted(pantry.filter { !$0.isStaple && !$0.isCookedMeal }).prefix(maxItems).enumerated().map { index, item in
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
        if let ask = request.ask { return askMessage(ask, request: request, pantryText: pantryText) }
        var parts = ["Food in the kitchen:\n" + (pantryText.isEmpty ? "(nothing)" : pantryText)]
        parts.append("Meal: \(request.meal.rawValue)")
        parts.append("Meals wanted: \(request.count)")
        if let wish = request.wish?.trimmingCharacters(in: .whitespacesAndNewlines), !wish.isEmpty {
            parts.append("They asked for: " + String(wish.prefix(maxAskLength)))
        }
        if let guide = request.guide, !guide.isEmpty {
            parts.append(guide.promptLines.joined(separator: "\n"))
        }
        if request.sharedWeek && request.count > 1 {
            parts.append("These meals are for different days of the same week and share this food. Spread the items across the meals: use each item in only one meal, unless there is clearly enough of it for more than one. Every meal should still use at least one item from the list where possible.")
        }
        parts.append("Servings: \(request.servings)")
        let instructions = IdeaFilter.allCases.filter(request.filters.contains).map(\.instruction)
        if !instructions.isEmpty { parts.append(instructions.joined(separator: "\n")) }
        if !request.avoid.isEmpty {
            parts.append("Not liked, so never suggest these or close variations:\n" + request.avoid.map { "- \($0)" }.joined(separator: "\n"))
        }
        if !request.alreadySuggested.isEmpty {
            parts.append("Already suggested:\n" + request.alreadySuggested.map { "- \($0)" }.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }
}

extension IdeasPrompt {
    /// Longest ask sent to Claude.
    static let maxAskLength = 120

    /// An asked-for recipe (LARD-78): what they asked for, then the kitchen, so options can use it.
    static func askMessage(_ ask: String, request: IdeasRequest, pantryText: String) -> String {
        var parts = ["Asked for: " + String(ask.prefix(maxAskLength))]
        parts.append("Food in the kitchen:\n" + (pantryText.isEmpty ? "(nothing)" : pantryText))
        parts.append("Options wanted: \(request.count)")
        parts.append("Servings: \(request.servings)")
        if !request.alreadySuggested.isEmpty {
            parts.append("Already suggested:\n" + request.alreadySuggested.map { "- \($0)" }.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }

    /// The full-recipe request (LARD-72): the pantry list, then the picked idea.
    static func detailMessage(_ outline: Recipe, pantryText: String, ids: [String: UUID]) -> String {
        let keyFor = Dictionary(ids.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        let uses = (outline.usesPantryIDs ?? []).compactMap { keyFor[$0] }
        var meal = ["Meal: \(outline.title)"]
        if let pitch = outline.pitch { meal.append("About: \(pitch)") }
        meal.append("Uses: " + (uses.isEmpty ? "(none named)" : uses.joined(separator: ", ")))
        let buy = outline.toBuy ?? []
        meal.append("To buy: " + (buy.isEmpty ? "nothing" : buy.joined(separator: ", ")))
        meal.append("Servings: \(outline.servings)")
        return "Food in the kitchen:\n" + (pantryText.isEmpty ? "(nothing)" : pantryText)
            + "\n\n" + meal.joined(separator: "\n")
    }
}

/// Fetches the ingredients and method for a short idea (LARD-72).
protocol RecipeDetailService: Sendable {
    func details(for outline: Recipe, pantry: [PantryItem]) async throws(MealIdeasError) -> Recipe
}

/// The full recipe from Claude: streamed with thinking off and the system prompt cached, like ideas.
struct ClaudeRecipeDetailService: RecipeDetailService {
    var client = ClaudeClient()
    var timings: IdeasTimingLog = .shared

    func details(for outline: Recipe, pantry: [PantryItem]) async throws(MealIdeasError) -> Recipe {
        guard let system = Prompts.text("recipe-detail"), let schema = Prompts.data("recipe-detail.schema", ext: "json") else {
            throw .claude(.badResponse)
        }
        let (pantryText, ids) = IdeasPrompt.pantryList(pantry)
        let message = IdeasPrompt.detailMessage(outline, pantryText: pantryText, ids: ids)
        let reply: ClaudeClient.StreamResult
        do {
            reply = try await client.streamJSONReply(.recipeDetail, system: system, text: message, schemaJSON: schema,
                                                     effort: "medium", maxTokens: 8_000) { _ in }
        } catch {
            throw .claude(error)
        }
        let recipe: Recipe
        do {
            recipe = try RecipeDetailParser.parse(reply.text, outline: outline, pantryIDs: ids, servings: outline.servings)
        } catch {
            throw .unreadable
        }
        timings.add(IdeasTiming(at: .now, streamed: true, kind: "recipe", firstText: reply.firstText?.seconds,
                                firstIdea: nil, total: reply.total.seconds,
                                inputTokens: reply.usage?.inputTokens, outputTokens: reply.usage?.outputTokens,
                                cacheReadTokens: reply.usage?.cacheReadInputTokens, ideas: 1))
        return recipe
    }
}

/// Real ideas from Claude, with the prompt and schema in Services/Prompts.
/// Streams, with thinking off and the system prompt cached, so the first idea shows quickly (LARD-69).
/// Ideas are short (LARD-72): title, pitch, time, kcal, pantry items used and anything to buy.
/// The recipe itself comes from `RecipeDetailService` when an idea is opened.
struct ClaudeMealIdeasService: MealIdeasService {
    var client = ClaudeClient()
    var timings: IdeasTimingLog = .shared

    func ideas(for request: IdeasRequest,
               onIdea: @escaping @Sendable (Recipe) async -> Void) async throws(MealIdeasError) -> IdeasParseResult {
        // An asked-for meal (LARD-78) has its own prompt, schema (with difficulty) and spend line.
        let name = request.ask == nil ? "meal-ideas" : "recipe-ask"
        let kind: ClaudeSpend.Kind = request.ask == nil ? .mealIdeas : .recipeAsk
        guard let system = Prompts.text(name), let schema = Prompts.data(name + ".schema", ext: "json") else {
            throw .claude(.badResponse)
        }
        let (pantryText, ids) = IdeasPrompt.pantryList(request.pantry)
        let message = IdeasPrompt.userMessage(request, pantryText: pantryText)
        let reader = StreamReaderBox(IdeasStreamReader(pantryIDs: ids, servings: request.servings))
        let started = ContinuousClock.now
        let firstIdea = FirstIdeaClock()

        let reply: ClaudeClient.StreamResult
        do {
            reply = try await client.streamJSONReply(kind, system: system, text: message, schemaJSON: schema,
                                                     effort: "low", maxTokens: 4_000) { text in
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
        timings.add(IdeasTiming(at: .now, streamed: true, kind: request.ask == nil ? "ideas" : "ask", firstText: reply.firstText?.seconds,
                                firstIdea: await firstIdea.value?.seconds, total: reply.total.seconds,
                                inputTokens: reply.usage?.inputTokens, outputTokens: reply.usage?.outputTokens,
                                cacheReadTokens: reply.usage?.cacheReadInputTokens, ideas: result.ideas.count))
        return result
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
    /// "ideas" (short ideas) or "recipe" (one full recipe). Nil on timings from before LARD-72.
    var kind: String? = nil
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
      {"title":"Chicken, leek & mushroom pie","minutes":45,"kcal_per_serving":650,"protein_g":38,"carbs_g":42,"fat_g":36,"servings":2,
       "ingredients":[
         {"name":"Chicken thighs","quantity":4,"unit":"count","pantry_id":null,"staple":false},
         {"name":"Leeks","quantity":2,"unit":"count","pantry_id":null,"staple":false},
         {"name":"Mushrooms","quantity":200,"unit":"g","pantry_id":null,"staple":false},
         {"name":"Double cream","quantity":150,"unit":"ml","pantry_id":null,"staple":false},
         {"name":"Butter","quantity":20,"unit":"g","pantry_id":null,"staple":false},
         {"name":"Puff pastry","quantity":1,"unit":"sheet","pantry_id":null,"staple":false},
         {"name":"Salt and pepper","quantity":null,"unit":"pinch","pantry_id":null,"staple":true}],
       "method":["Brown the chicken in the butter, then set it aside.","Soften the leeks and mushrooms for 8 minutes.","Return the chicken, add the cream and season.","Tip into a dish, top with the pastry and bake at 200°C for 25 minutes."]},
      {"title":"Spinach & cheddar frittata","minutes":20,"kcal_per_serving":420,"protein_g":28,"carbs_g":6,"fat_g":31,"servings":2,
       "ingredients":[
         {"name":"Eggs","quantity":6,"unit":"count","pantry_id":null,"staple":false},
         {"name":"Spinach","quantity":1,"unit":"pack","pantry_id":null,"staple":false},
         {"name":"Cheddar","quantity":80,"unit":"g","pantry_id":null,"staple":false},
         {"name":"Olive oil","quantity":1,"unit":"tbsp","pantry_id":null,"staple":true}],
       "method":["Wilt the spinach in a little oil in an ovenproof pan.","Beat the eggs with most of the cheddar and season.","Pour over the spinach and cook gently for 5 minutes.","Scatter the rest of the cheese on top and grill until set."]},
      {"title":"Creamy chicken & spinach pasta","minutes":25,"kcal_per_serving":720,"protein_g":42,"carbs_g":78,"fat_g":26,"servings":2,
       "ingredients":[
         {"name":"Chicken thighs","quantity":2,"unit":"count","pantry_id":null,"staple":false},
         {"name":"Spinach","quantity":0.5,"unit":"pack","pantry_id":null,"staple":false},
         {"name":"Double cream","quantity":100,"unit":"ml","pantry_id":null,"staple":false},
         {"name":"Penne","quantity":200,"unit":"g","pantry_id":null,"staple":false},
         {"name":"Parmesan","quantity":30,"unit":"g","pantry_id":null,"staple":false}],
       "method":["Cook the pasta.","Fry the chicken, sliced, until cooked through.","Add the cream and spinach and stir until wilted.","Toss with the pasta and parmesan."]}
    ]}
    """

    static let pitches = [
        "Chicken, leek & mushroom pie": "Creamy pie under puff pastry, using the leeks before they go.",
        "Spinach & cheddar frittata": "Quick eggy supper that finishes the spinach.",
        "Creamy chicken & spinach pasta": "Weeknight pasta with chicken and wilted spinach.",
    ]

    /// The fixture as short ideas (LARD-72), matched to the pantry by name.
    static func outline(_ recipe: Recipe, pantry: [PantryItem]) -> Recipe {
        var short = recipe
        short.ingredients = []
        short.method = []
        short.pitch = pitches[recipe.title]
        short.usesPantryIDs = recipe.ingredients.compactMap { RecipeMatching.match($0, in: pantry)?.id }
        short.toBuy = RecipeMatching.missing(recipe.ingredients, in: pantry).map(\.name)
        return short
    }

    /// Time before each idea arrives, as if streaming.
    var delay: Duration = .seconds(1)
    /// False gives full recipes straight away, as before LARD-72 (tests of the full-recipe screens).
    var short = true

    /// Like Claude's week (LARD-83): every other lunch that can be is last night's dinner.
    func week(for request: WeekPlanRequest,
              onMeal: @escaping @Sendable (PlannedMeal) async -> Void) async throws(MealIdeasError) {
        let dinners = request.meals.map(\.key).filter { $0.slot == .dinner }
        let leftovers = request.gaps.filter { $0.slot == .lunch }.compactMap { lunch -> (DraftKey, DraftKey)? in
            dinners.first { Calendar.current.date(byAdding: .day, value: 1, to: $0.day) == lunch.day }.map { (lunch, $0) }
        }.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        let linked = Set(leftovers.map(\.0))
        var rest = request
        rest.meals.removeAll { linked.contains($0.key) }
        try await ideasWeek(for: rest, onMeal: onMeal)
        for (lunch, dinner) in leftovers { await onMeal(.leftovers(lunch, of: dinner)) }
    }

    func ideas(for request: IdeasRequest,
               onIdea: @escaping @Sendable (Recipe) async -> Void) async throws(MealIdeasError) -> IdeasParseResult {
        do {
            var result = try IdeasParser.parse(Self.reply, pantryIDs: [:], servings: request.servings)
            if short { result.ideas = result.ideas.map { Self.outline($0, pantry: request.pantry) } }
            // Like Claude, only meals for the meal asked for (LARD-79), when any of the three fit.
            let fitting = result.ideas.filter { $0.meals.contains(request.meal) }
            if !fitting.isEmpty { result.ideas = fitting }
            // A typed swap request (LARD-89): the canned three, named for it, so it shows it was used.
            if let wish = request.wish, !wish.isEmpty {
                result.ideas = result.ideas.map { idea in
                    var copy = idea
                    copy.id = UUID()
                    copy.title += " · \(wish)"
                    return copy
                }
            }
            // An asked-for meal (LARD-78): the canned three, marked as options, with a difficulty.
            if request.ask != nil {
                let levels = ["Easy", "Medium", "Harder"]
                result.ideas = result.ideas.enumerated().map { index, idea in
                    var copy = idea
                    copy.id = UUID()
                    copy.title += " · option \(index + 1)"
                    copy.difficulty = levels[index % levels.count]
                    return copy
                }
            }
            // "Plan my week" asks for as many as it has gaps: vary the three to make up the number.
            if request.count != 3 {
                let base = result.ideas
                result.ideas = (0..<request.count).map { index in
                    var copy = base[index % base.count]
                    if index >= base.count { copy.id = UUID(); copy.title += " · variation \(index / base.count + 1)" }
                    return copy
                }
            }
            // "More ideas" in the simulator: give fresh ids so the list grows visibly.
            if !request.alreadySuggested.isEmpty {
                // Like Claude, avoid what's listed: "Pie · again", then "Pie · again 2"…
                let listed = Set(request.alreadySuggested)
                result.ideas = result.ideas.map { idea in
                    var copy = idea
                    copy.id = UUID()
                    var n = 1
                    repeat {
                        copy.title = idea.title + (n == 1 ? " · again" : " · again \(n)")
                        n += 1
                    } while listed.contains(copy.title)
                    return copy
                }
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

/// Full recipes for the fixture's short ideas, after a pause as if Claude were writing them.
struct FixtureRecipeDetailService: RecipeDetailService {
    var delay: Duration = .milliseconds(1500)

    func details(for outline: Recipe, pantry: [PantryItem]) async throws(MealIdeasError) -> Recipe {
        try? await Task.sleep(for: delay)
        // Fixture titles are "Pie · again" or "Pie · variation 2": the recipe is the plain one.
        let title = String(outline.title.split(separator: " · ").first ?? Substring(outline.title))
        guard let full = try? IdeasParser.parse(FixtureMealIdeasService.reply, pantryIDs: [:], servings: outline.servings)
            .ideas.first(where: { $0.title == title }) else { throw .unreadable }
        var recipe = outline
        recipe.ingredients = full.ingredients
        recipe.method = full.method
        recipe.proteinG = full.proteinG
        recipe.carbsG = full.carbsG
        recipe.fatG = full.fatG
        return recipe
    }
}
