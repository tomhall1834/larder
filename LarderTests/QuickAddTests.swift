import Foundation
import SwiftData
import Testing
@testable import Larder

/// LARD-114: the quick-add quiz and Today's snack buttons.
@MainActor
@Suite struct QuickAddTests {
    private let foods: [String: CoFIDFood] = Dictionary(
        CoFIDDatabase.load().map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })

    private func item(_ name: String) throws -> QuickAdd.Item {
        try #require(QuickAdd.categories.flatMap(\.items).first { $0.name == name })
    }

    @Test func everyFoodIsInTheBundledTable() {
        for code in QuickAdd.allCodes { #expect(foods[code] != nil, "\(code) missing from CoFID") }
    }

    @Test func namesAreUnique() {
        let names = QuickAdd.categories.flatMap(\.items).map(\.name)
        #expect(Set(names).count == names.count)
    }

    @Test func everyItemHasBelievableCalories() {
        for item in QuickAdd.categories.flatMap(\.items) {
            let kcal = QuickAdd.nutrition(item, milk: .semiSkimmed, sugars: 0, foods: foods).roundedKcal
            #expect((5...600).contains(kcal), "\(item.name): \(kcal) kcal")
        }
    }

    @Test func milkAndSugarChangeHotDrinks() throws {
        let flatWhite = try item("Flat white")
        let semi = QuickAdd.nutrition(flatWhite, milk: .semiSkimmed, sugars: 0, foods: foods)
        let whole = QuickAdd.nutrition(flatWhite, milk: .whole, sugars: 0, foods: foods)
        let sweet = QuickAdd.nutrition(flatWhite, milk: .semiSkimmed, sugars: 2, foods: foods)
        #expect(semi.roundedKcal == 70)     // 150 ml semi-skimmed at 46 per 100 + 30 ml coffee
        #expect(whole.kcal > semi.kcal)
        #expect(abs(sweet.kcal - semi.kcal - 31.52) < 0.01)  // 8 g sugar at 394 per 100
        // Milk and sugar don't touch a banana.
        let banana = try item("Banana")
        #expect(QuickAdd.nutrition(banana, milk: .whole, sugars: 2, foods: foods)
                == QuickAdd.nutrition(banana, milk: .skimmed, sugars: 0, foods: foods))
    }

    @Test func detailSaysHowItsTaken() throws {
        #expect(QuickAdd.detail(try item("Tea with milk"), milk: .soya, sugars: 1) == "Soya, 1 sugar · 1 mug · Quick add")
        #expect(QuickAdd.detail(try item("Apple"), milk: .soya, sugars: 1) == "1 medium · Quick add")
    }

    @Test func savingSkipsOnesAlreadySaved() throws {
        let context = ModelContext(try PrivateStore.makeContainer(inMemory: true))
        let existing = Usual(name: "flat  WHITE", kind: .snack, nutrition: Nutrition(kcal: 120, protein: 0, carbs: 0, fat: 0))
        context.insert(existing)
        let made = QuickAdd.usuals(for: [try item("Flat white"), try item("Banana")], milk: .semiSkimmed, sugars: 0,
                                   foods: foods, existing: [existing])
        #expect(made.map(\.name) == ["Banana"])
        #expect(made[0].kind == .snack && made[0].amount == "1 medium" && made[0].kcal == 89)
    }

    @Test func quickAddButtonsAreSnacksByUse() {
        let samples = Usual.samples
        let quick = UsualBook.quickAdd(samples)
        #expect(quick.allSatisfy { $0.kind == .snack })
        #expect(quick.map(\.name) == ["Flat white", "Protein bar", "Greek yoghurt & honey"])
        #expect(UsualBook.quickAdd(samples, limit: 1).count == 1)
    }
}
