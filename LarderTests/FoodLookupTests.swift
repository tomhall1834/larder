import Foundation
import SwiftData
import Testing
@testable import Larder

/// LARD-104: look up a food in the breakfast slot, log several things at once, and remember them.
@MainActor
@Suite struct FoodLookupTests {
    private let container = try! PrivateStore.makeContainer(inMemory: true)

    private func draft(_ name: String, kcal: Double, grams: Double? = nil) -> LogDraft {
        let amount: FoodCandidate.Amount = grams == nil ? .portion : .per100(unit: "g")
        var draft = LogDraft(FoodCandidate(name: name, nutrition: Nutrition(kcal: kcal, protein: 1, carbs: 10, fat: 1),
                                           source: .search, amount: amount))
        if let grams { draft.setQuantity(grams) }
        return draft
    }

    @Test func brandSearchKeepsProductsWithCalories() throws {
        let json = """
        {"count": 3, "products": [
          {"product_name": "Weetabix Original", "brands": "Weetabix", "serving_size": "2 biscuits (37.5 g)",
           "nutriments": {"energy-kcal_serving": 136, "proteins_serving": 4.5, "carbohydrates_serving": 26, "fat_serving": 0.8,
                          "energy-kcal_100g": 362}},
          {"product_name": "Weetabix Chocolate", "brands": "Weetabix", "nutriments": {}},
          {"product_name": "Weetabix Minis", "brands": "Weetabix", "nutriments": {"energy-kcal_100g": 380}}
        ]}
        """
        let found = try OpenFoodFacts.candidates(fromSearch: Data(json.utf8))
        #expect(found.map(\.name) == ["Weetabix Original", "Weetabix Minis"])
        #expect(found[0].amount == .portion)
        #expect(found[0].nutrition.roundedKcal == 136)
        #expect(found[0].detail == "Weetabix · per serving (2 biscuits (37.5 g))")
        #expect(found[0].source == .search)
        #expect(found[1].amount == .per100(unit: "g"))
    }

    /// Open Food Facts' search service answers with "hits" and brand tags (Tommy, 09/12: rum and
    /// coke search failed on the old page).
    @Test func searchServiceHitsAreRead() throws {
        let json = """
        {"hits": [
          {"code": "5011007027087", "brands": ["xx:Havana Club"], "product_name": "Havana Club Cola",
           "nutriments": {"energy-kcal_100g": 56, "carbohydrates_100g": 12}},
          {"code": "9311866009320", "brands": ["xx:Bundaberg"], "product_name": "Rum & Coke",
           "nutriments": {"sugars_100g": 0}}
        ]}
        """
        let found = try OpenFoodFacts.candidates(fromSearch: Data(json.utf8))
        #expect(found.map(\.name) == ["Havana Club Cola"])
        #expect(found[0].detail?.hasPrefix("Havana Club") == true)
        #expect(OpenFoodFacts.searchURL("rum and coke").host == "search.openfoodfacts.org")
    }

    @Test func rememberedFoodsComeUpInSearch() {
        let weetabix = Usual(name: "Weetabix Original", kind: .meal, nutrition: Nutrition(kcal: 136), amount: "1 portion")
        let milk = Usual(name: "Milk, semi-skimmed", kind: .snack, nutrition: Nutrition(kcal: 70), amount: "150 ml")
        var combo = UsualDraft()
        combo.name = "Weetabix breakfast"
        combo.kind = .combo
        combo.parts = [weetabix.asPart, milk.asPart]
        let usuals = [weetabix, milk, combo.makeUsual()]
        context.insertAll(usuals)
        #expect(UsualBook.search("weet", in: usuals).map(\.name) == ["Weetabix Original"])
        #expect(UsualBook.search("semi milk", in: usuals).map(\.name) == ["Milk, semi-skimmed"])
        #expect(UsualBook.search("", in: usuals).isEmpty)
        let candidate = UsualBook.candidate(milk)
        #expect(candidate.detail == "Yours · 150 ml")
        #expect(candidate.nutrition.roundedKcal == 70)
    }

    @Test func severalThingsAreLoggedTogether() {
        let model = LogFoodModel(photos: FixtureFoodPhotoService(delay: .zero))
        model.choose(draft("Weetabix Original", kcal: 136).candidate)
        model.addAnother()
        model.choose(draft("Milk, semi-skimmed, pasteurised", kcal: 46, grams: 150).candidate)
        model.draft?.setQuantity(150)
        model.addAnother()
        model.choose(draft("Sugar, white", kcal: 400, grams: 15).candidate)
        model.draft?.setQuantity(15)
        #expect(model.basket.count == 2)
        #expect(model.items.count == 3)
        #expect(model.totalKcal == 136 + 69 + 60)
        #expect(model.draft != nil && model.query.isEmpty)
        model.remove(at: 1)
        #expect(model.items.map(\.name) == ["Weetabix Original", "Sugar, white"])
    }

    @Test func aBreakfastOfSeveralThingsIsSavedAsOneUsual() {
        let items = [draft("Weetabix Original", kcal: 136), draft("Milk, semi-skimmed, pasteurised", kcal: 46, grams: 150),
                     draft("Sugar, white", kcal: 400, grams: 15)]
        #expect(UsualBook.comboName(items.map(\.name)) == "Weetabix Original, Milk & Sugar")
        let combo = UsualBook.saveCombo(items, into: [])
        #expect(combo?.kind == .combo)
        #expect(combo?.parts.map(\.kcal) == [136, 69, 60])
        #expect(combo?.kcal == 265)
        #expect(UsualBook.saveCombo([items[0]], into: []) == nil)
        // The same breakfast again updates it rather than saving a second one.
        if let combo { context.insert(combo); #expect(UsualBook.saveCombo(items, into: [combo]) == nil) }
        #expect(combo?.timesLogged == 2)
    }

    /// LARD-105: a deleted entry can be put back, with new Health samples.
    @Test func aDeletedEntryCanBePutBack() {
        let entry = FoodLogEntry(name: "Weetabix Original", kcal: 136, proteinG: 4.5, carbsG: 26, fatG: 0.8,
                                 meal: "breakfast", source: "Search", loggedAt: Date(timeIntervalSince1970: 1_000))
        entry.amount = "1 portion"
        let copy = entry.copy()
        #expect(copy.name == entry.name && copy.kcal == 136 && copy.meal == "breakfast" && copy.amount == "1 portion")
        #expect(copy.loggedAt == entry.loggedAt && copy.carbsG == 26)
        #expect(copy.healthID != entry.healthID)
    }

    private var context: ModelContext { container.mainContext }
}

private extension ModelContext {
    func insertAll(_ models: [Usual]) { models.forEach(insert) }
}
