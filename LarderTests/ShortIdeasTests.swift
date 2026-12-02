import Foundation
import Testing
@testable import Larder

/// LARD-72: short ideas first, the full recipe when one is opened or planned.
@MainActor
@Suite struct ShortIdeasTests {
    private let chicken = UUID()
    private let spinach = UUID()

    private var pantry: [PantryItem] {
        [PantryItem(id: chicken, name: "Chicken thighs", location: .fridge, quantity: 6, useBy: .now.addingTimeInterval(86_400)),
         PantryItem(id: spinach, name: "Spinach", location: .fridge, quantity: 1, unit: .pack)]
    }

    // MARK: Parsing

    @Test func parsesShortIdeas() throws {
        let reply = """
        {"ideas":[{"title":"Chicken & spinach pasta","pitch":"Creamy pasta that finishes the spinach.",
          "minutes":25,"kcal_per_serving":700,"uses":["p1","p2","p1","p99"],"buy":["Penne","  "]}]}
        """
        let result = try IdeasParser.parse(reply, pantryIDs: ["p1": chicken, "p2": spinach], servings: 2)
        let idea = try #require(result.ideas.first)
        #expect(result.skipped == 0)
        #expect(idea.isOutline)
        #expect(idea.pitch == "Creamy pasta that finishes the spinach.")
        #expect(idea.minutes == 25)
        #expect(idea.kcalPerServing == 700)
        #expect(idea.servings == 2)
        // Repeats and made-up ids are dropped; blank names to buy too.
        #expect(idea.usesPantryIDs == [chicken, spinach])
        #expect(idea.toBuy == ["Penne"])
    }

    @Test func shortIdeaWithoutATitleIsSkipped() throws {
        let reply = #"{"ideas":[{"pitch":"No name","minutes":10,"kcal_per_serving":null,"uses":[],"buy":[]}]}"#
        let result = try IdeasParser.parse(reply, pantryIDs: [:], servings: 2)
        #expect(result.ideas.isEmpty)
        #expect(result.skipped == 1)
    }

    @Test func streamReaderHandsOverShortIdeasOneByOne() {
        var reader = IdeasStreamReader(pantryIDs: ["p1": chicken], servings: 2)
        let first = #"{"ideas":[{"title":"Pie","pitch":"A pie.","minutes":45,"kcal_per_serving":600,"uses":["p1"],"buy":[]},"#
        #expect(reader.read(first).map(\.title) == ["Pie"])
        let both = first + #"{"title":"Soup","pitch":"A soup.","minutes":30,"kcal_per_serving":300,"uses":[],"buy":[]}]}"#
        #expect(reader.read(both).map(\.title) == ["Soup"])
        #expect(reader.ideas.count == 2)
    }

    @Test func fullRecipeKeepsTheIdeaAndAddsTheDetails() throws {
        let outline = Recipe(title: "Pie", minutes: 45, kcalPerServing: 600, servings: 2, ingredients: [], method: [],
                             pitch: "A pie.", usesPantryIDs: [chicken], toBuy: ["Puff pastry"])
        let reply = """
        {"minutes":50,"kcal_per_serving":null,"servings":2,
         "ingredients":[{"name":"Chicken thighs","quantity":4,"unit":"count","pantry_id":"p1","staple":false},
                        {"name":"Puff pastry","quantity":1,"unit":"sheet","pantry_id":null,"staple":false}],
         "method":["Brown the chicken.","Top with pastry and bake."]}
        """
        let recipe = try RecipeDetailParser.parse(reply, outline: outline, pantryIDs: ["p1": chicken], servings: 2)
        #expect(recipe.id == outline.id)
        #expect(recipe.title == "Pie")
        #expect(recipe.pitch == "A pie.")
        #expect(!recipe.isOutline)
        #expect(recipe.minutes == 50)
        // Null kcal keeps the idea's estimate.
        #expect(recipe.kcalPerServing == 600)
        #expect(recipe.ingredients.first?.pantryID == chicken)
        #expect(recipe.method.count == 2)
    }

    @Test(arguments: ["", "nope", #"{"minutes":10,"ingredients":[],"method":["Cook."]}"#,
                      #"{"ingredients":[{"name":"Rice","quantity":1,"unit":"g","pantry_id":null,"staple":false}],"method":[]}"#])
    func fullRecipeThatCantBeUsedThrows(reply: String) {
        let outline = Recipe(title: "Pie", ingredients: [], method: [])
        #expect(throws: IdeasParseError.self) {
            try RecipeDetailParser.parse(reply, outline: outline, pantryIDs: [:], servings: 2)
        }
    }

    // MARK: Prompt and cards

    @Test func fullRecipeRequestNamesTheIdeaAndItsPantryIDs() {
        let (text, ids) = IdeasPrompt.pantryList(pantry)
        let outline = Recipe(title: "Pie", servings: 3, ingredients: [], method: [], pitch: "A pie.",
                             usesPantryIDs: [spinach], toBuy: [])
        let message = IdeasPrompt.detailMessage(outline, pantryText: text, ids: ids)
        let spinachKey = ids.first { $0.value == spinach }!.key
        #expect(message.contains("Meal: Pie"))
        #expect(message.contains("About: A pie."))
        #expect(message.contains("Uses: \(spinachKey)"))
        #expect(message.contains("To buy: nothing"))
        #expect(message.contains("Servings: 3"))
    }

    @Test func cardLinesForAShortIdea() {
        let idea = Recipe(title: "Pasta", ingredients: [], method: [], usesPantryIDs: [chicken, UUID(), spinach],
                          toBuy: ["Penne", "Parmesan"])
        #expect(RecipeMatching.usesLine(for: idea, in: pantry) == "Uses: chicken thighs, spinach")
        #expect(RecipeMatching.needLine(for: idea, in: pantry) == "Buy: penne, parmesan")
        let nothing = Recipe(title: "Frittata", ingredients: [], method: [], usesPantryIDs: [], toBuy: [])
        #expect(RecipeMatching.usesLine(for: nothing, in: pantry) == nil)
        #expect(RecipeMatching.needLine(for: nothing, in: pantry) == "Nothing to buy")
    }

    @Test func recipesSavedBeforeShortIdeasStillLoad() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","title":"Pie","servings":2,"ingredients":[{"id":"7F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"Eggs","quantity":2,"unit":"count","isStaple":false}],"method":["Cook."]}"#
        let recipe = try JSONDecoder().decode(Recipe.self, from: Data(old.utf8))
        #expect(recipe.pitch == nil)
        #expect(!recipe.isOutline)
    }

    // MARK: Fetching once and saving

    final class CountingDetails: RecipeDetailService, @unchecked Sendable {
        private let lock = NSLock()
        private var _calls = 0
        var fail = false
        var calls: Int { lock.withLock { _calls } }

        func details(for outline: Recipe, pantry: [PantryItem]) async throws(MealIdeasError) -> Recipe {
            lock.withLock { _calls += 1 }
            try? await Task.sleep(for: .milliseconds(20))
            if lock.withLock({ fail }) { throw .claude(.offline) }
            return try await FixtureRecipeDetailService(delay: .zero).details(for: outline, pantry: pantry)
        }
    }

    private func settle(_ model: IdeasModel) async {
        for _ in 0..<200 where model.isLoading { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func openingAnIdeaFetchesItOnceAndSavesIt() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "ideas-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let details = CountingDetails()
        let spend = ClaudeSpendLedger(defaults: UserDefaults(suiteName: "ShortIdeasTests-\(UUID().uuidString)")!)
        let model = IdeasModel(service: FixtureMealIdeasService(delay: .zero), details: details,
                               cache: IdeasCache(file: file), spend: spend)
        model.open(pantry: pantry)
        await settle(model)
        let idea = try #require(model.ideas.first)
        #expect(idea.isOutline)
        #expect(idea.pitch != nil)
        #expect(idea.usesPantryIDs?.contains(chicken) == true)

        // Opening and planning at the same moment: one call.
        async let opened = model.fullRecipe(idea, pantry: pantry)
        async let planned = model.fullRecipe(idea, pantry: pantry)
        let (a, b) = try await (opened, planned)
        #expect(details.calls == 1)
        #expect(a == b)
        #expect(!a.isOutline)
        #expect(a.id == idea.id)
        #expect(model.ideas.first == a)

        // Opening it again, or after a relaunch, needs no call.
        _ = try await model.fullRecipe(idea, pantry: pantry)
        #expect(details.calls == 1)
        let relaunched = IdeasModel(service: FixtureMealIdeasService(delay: .zero), details: details,
                                    cache: IdeasCache(file: file), spend: spend)
        relaunched.open(pantry: pantry)
        #expect(relaunched.ideas.first?.isOutline == false)
        #expect(relaunched.ideas.dropFirst().allSatisfy { $0.isOutline })
    }

    @Test func failedFetchLeavesTheIdeaAndCanBeRetried() async throws {
        let details = CountingDetails()
        details.fail = true
        let spend = ClaudeSpendLedger(defaults: UserDefaults(suiteName: "ShortIdeasTests-\(UUID().uuidString)")!)
        let model = IdeasModel(service: FixtureMealIdeasService(delay: .zero), details: details,
                               cache: IdeasCache(file: nil), spend: spend)
        model.open(pantry: pantry)
        await settle(model)
        let idea = try #require(model.ideas.first)

        await #expect(throws: MealIdeasError.claude(.offline)) { try await model.fullRecipe(idea, pantry: pantry) }
        #expect(model.ideas.first?.isOutline == true)

        details.fail = false
        let recipe = try await model.fullRecipe(idea, pantry: pantry)
        #expect(!recipe.isOutline)
        #expect(details.calls == 2)
    }

    @Test func aFullRecipeIsReturnedWithoutACall() async throws {
        let details = CountingDetails()
        let model = IdeasModel(service: FixtureMealIdeasService(delay: .zero, short: false), details: details,
                               cache: IdeasCache(file: nil),
                               spend: ClaudeSpendLedger(defaults: UserDefaults(suiteName: "ShortIdeasTests-\(UUID().uuidString)")!))
        let recipe = try await model.fullRecipe(Recipe.samples[0], pantry: pantry)
        #expect(recipe == Recipe.samples[0])
        #expect(details.calls == 0)
    }
}
