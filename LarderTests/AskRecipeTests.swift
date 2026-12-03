import Foundation
import Testing
@testable import Larder

/// LARD-78: "Ask for a recipe", e.g. "sourdough bread".
@MainActor
@Suite struct AskRecipeTests {
    final class Counting: MealIdeasService, @unchecked Sendable {
        private let lock = NSLock()
        private var _requests: [IdeasRequest] = []
        var requests: [IdeasRequest] { lock.withLock { _requests } }
        func ideas(for request: IdeasRequest,
                   onIdea: @escaping @Sendable (Recipe) async -> Void) async throws(MealIdeasError) -> IdeasParseResult {
            lock.withLock { _requests.append(request) }
            return try await FixtureMealIdeasService(delay: .zero).ideas(for: request, onIdea: onIdea)
        }
    }

    private var pantry: [PantryItem] {
        [PantryItem(name: "Chicken thighs", location: .fridge, quantity: 4),
         PantryItem(name: "Eggs", location: .fridge, quantity: 6)]
    }

    private func model(_ service: Counting) -> IdeasModel {
        IdeasModel(service: service, details: FixtureRecipeDetailService(delay: .zero),
                   cache: IdeasCache(file: nil), askCache: AskCache(file: nil), spend: ClaudeSpendLedger(defaults: freshDefaults()))
    }

    private func settle(_ model: IdeasModel) async {
        for _ in 0..<400 where model.isAsking { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func sameAskInOtherWordsIsTheSameKey() {
        #expect(AskCache.key("Give me a recipe for sourdough bread") == "sourdough bread")
        #expect(AskCache.key("  Sourdough  Bread! ") == "sourdough bread")
        #expect(AskCache.key("Crème brûlée") == AskCache.key("creme brulee"))
        #expect(AskCache.key("Fish pie") != AskCache.key("Fish pies, please"))
    }

    @Test func threeOptionsThenAskingAgainCostsNothing() async {
        let service = Counting()
        let model = model(service)
        model.askText = "Sourdough bread"
        model.ask(pantry: pantry)
        await settle(model)
        #expect(service.requests.count == 1)
        #expect(service.requests[0].ask == "Sourdough bread")
        #expect(service.requests[0].count == 3)
        #expect(model.askOptions.count == 3)
        #expect(model.askOptions.allSatisfy { $0.difficulty != nil && $0.isOutline })
        let first = model.askOptions.map(\.id)

        model.clearAsk()
        #expect(model.asked == nil)
        model.askText = "give me a recipe for sourdough bread"
        model.ask(pantry: pantry)
        #expect(service.requests.count == 1)
        #expect(model.askOptions.map(\.id) == first)
        #expect(model.asked == "Sourdough bread")
    }

    @Test func moreOptionsAreDifferentAndSaved() async {
        let service = Counting()
        let model = model(service)
        model.askText = "Fish pie"
        model.ask(pantry: pantry)
        await settle(model)
        let titles = model.askOptions.map(\.title)
        model.moreOptions(pantry: pantry)
        await settle(model)
        #expect(service.requests.count == 2)
        #expect(service.requests[1].alreadySuggested == titles)
        #expect(model.askOptions.count == 6)
        #expect(Set(model.askOptions.map(\.title)).count == 6)
        #expect(model.askCache.entry(for: "fish pie", servings: 2)?.options.count == 6)
    }

    @Test func openingAnOptionFetchesTheRecipeOnceAndSavesIt() async throws {
        let service = Counting()
        let model = model(service)
        model.askText = "Fish pie"
        model.ask(pantry: pantry)
        await settle(model)
        let option = try #require(model.askOptions.first)
        let full = try await model.fullRecipe(option, pantry: pantry)
        #expect(!full.isOutline)
        #expect(model.askOptions.first?.isOutline == false)
        #expect(model.askCache.entry(for: "Fish pie", servings: 2)?.options.first?.isOutline == false)
        // Asked for again: the saved full recipe, no call.
        #expect(try await model.fullRecipe(option, pantry: pantry).method == full.method)
    }

    @Test func emptyAskDoesNothing() {
        let service = Counting()
        let model = model(service)
        model.askText = "   "
        model.ask(pantry: pantry)
        #expect(model.asked == nil)
        #expect(!model.isAsking)
        #expect(service.requests.isEmpty)
    }

    @Test func optionsAreMarkedWithWhatsInAndWhatToBuy() throws {
        let items = pantry
        let (_, ids) = IdeasPrompt.pantryList(items)
        let chickenKey = try #require(ids.first { $0.value == items[0].id }?.key)
        let reply = """
        {"ideas":[{"title":"Chicken & leek pie","pitch":"Classic pie.","minutes":60,"kcal_per_serving":600,
          "difficulty":"medium","uses":["\(chickenKey)"],"buy":["Puff pastry","Leeks"]}]}
        """
        let option = try #require(IdeasParser.parse(reply, pantryIDs: ids, servings: 2).ideas.first)
        #expect(option.difficulty == "Medium")
        #expect(option.usesPantryIDs == [items[0].id])
        #expect(RecipeMatching.usesLine(for: option, in: items)?.contains("chicken thighs") == true)
        #expect(RecipeMatching.needLine(for: option, in: items).lowercased().contains("puff pastry"))
        // An unknown difficulty is dropped rather than shown.
        #expect(IdeasParser.difficulty("impossible") == nil)
    }

    @Test func askMessageNamesTheDishAndTheKitchen() {
        let request = IdeasRequest(pantry: [], servings: 2, filters: [.useItUp], alreadySuggested: ["Classic loaf"],
                                   count: 3, ask: String(repeating: "x", count: 300))
        let message = IdeasPrompt.userMessage(request, pantryText: "[p1] Flour")
        #expect(message.hasPrefix("Asked for: "))
        #expect(message.contains("[p1] Flour"))
        #expect(message.contains("Options wanted: 3"))
        #expect(message.contains("- Classic loaf"))
        // Pantry filters don't apply to an asked-for dish, and the ask is capped.
        #expect(!message.contains(IdeaFilter.useItUp.instruction))
        #expect(!message.contains(String(repeating: "x", count: 121)))
    }

    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "AskRecipeTests-\(UUID().uuidString)")!
    }
}
