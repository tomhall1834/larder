import Foundation
import Testing
@testable import Larder

struct UsualBookTests {
    private func usual(_ name: String, _ kind: UsualKind = .meal, kcal: Int = 100, times: Int = 0,
                       last: Date? = nil) -> Usual {
        let usual = Usual(name: name, kind: kind, nutrition: Nutrition(kcal: Double(kcal)))
        usual.timesLogged = times
        usual.lastLoggedAt = last
        return usual
    }

    @Test func chipsAreMostUsedThenMostRecent() {
        let now = Date.now
        let list = [usual("A", times: 1), usual("B", times: 5), usual("C", times: 1, last: now),
                    usual("D"), usual("E"), usual("F"), usual("G", times: 2)]
        #expect(UsualBook.chips(list, limit: 4).map(\.name) == ["B", "G", "C", "A"])
    }

    @Test func groupsAreCombosMealsSnacksAndCanBeFiltered() {
        let list = [usual("Bar", .snack), usual("Pie"), usual("Breakfast", .combo)]
        #expect(UsualBook.groups(list).map(\.kind) == [.combo, .meal, .snack])
        #expect(UsualBook.groups(list, showing: .snack).map { $0.usuals.map(\.name) } == [["Bar"]])
        #expect(UsualBook.groups([usual("Pie")]).map(\.kind) == [.meal])
    }

    @Test func namesMatchIgnoringCaseAccentsAndSpaces() {
        let list = [usual("Crème  fraîche pot")]
        #expect(UsualBook.matching(" creme fraiche POT ", in: list) != nil)
        #expect(UsualBook.matching("creme fraiche", in: list) == nil)
    }

    @Test func savingADraftMakesAUsualOfTheRightKind() throws {
        var draft = LogDraft(FoodCandidate(name: "Protein bar", nutrition: Nutrition(kcal: 214, protein: 20), source: .barcode))
        let snack = try #require(UsualBook.save(draft, meal: .snack, into: []))
        #expect(snack.kind == .snack)
        #expect(snack.kcal == 214)
        #expect(snack.detail == "Barcode · 1 portion")
        #expect(snack.timesLogged == 1)

        draft.setQuantity(1.5)
        let meal = try #require(UsualBook.save(draft, meal: .lunch, into: []))
        #expect(meal.kind == .meal)
        #expect(meal.kcal == 321)
        #expect(meal.amount == "1½ portions")
    }

    @Test func savingTheSameNameUpdatesInsteadOfDuplicating() {
        let existing = usual("Protein bar", .snack, kcal: 200, times: 3)
        var draft = LogDraft(FoodCandidate(name: "protein bar", nutrition: Nutrition(kcal: 214), source: .barcode))
        draft.name = "Protein bar"
        #expect(UsualBook.save(draft, meal: .snack, into: [existing]) == nil)
        #expect(existing.kcal == 214)
        #expect(existing.timesLogged == 4)
    }

    @Test func editedPhotoEstimatesSaySo() {
        var draft = LogDraft(FoodCandidate(name: "Yoghurt", nutrition: Nutrition(kcal: 150), source: .photo(.low)))
        #expect(UsualBook.detail(for: draft) == "Photo estimate · 1 portion")
        draft.kcalOverride = 170
        #expect(UsualBook.detail(for: draft) == "Photo, then edited · 1 portion")
    }

    @Test func cookedRecipesSaveOnePortionAndUpdateOnRecook() throws {
        var recipe = Recipe.samples[0]
        recipe.kcalPerServing = 650
        let saved = try #require(UsualBook.save(recipe: recipe, into: []))
        #expect(saved.kind == .meal)
        #expect(saved.kcal == 650)
        #expect(saved.detail == "1 portion · from your plan")
        #expect(saved.recipeID == recipe.id.uuidString)

        recipe.kcalPerServing = 600
        #expect(UsualBook.save(recipe: recipe, into: [saved]) == nil)
        #expect(saved.kcal == 600)

        recipe.kcalPerServing = nil
        #expect(UsualBook.save(recipe: recipe, into: []) == nil)
    }

    @Test func aComboLogsEachPart() {
        let combo = Usual.samples[0]
        #expect(combo.kind == .combo)
        #expect(combo.kcal == 490)
        let entries = UsualBook.entries(for: combo, meal: .breakfast)
        #expect(entries.map(\.name) == ["Porridge & banana", "Flat white"])
        #expect(entries.map(\.kcal).reduce(0, +) == 490)
        #expect(entries.allSatisfy { $0.source == UsualBook.logSource && $0.meal == "breakfast" })
    }

    @Test func aSingleUsualLogsOneEntryWithItsMacros() {
        let bar = Usual(name: "Bar", kind: .snack, nutrition: Nutrition(kcal: 210, protein: 20, carbs: 16, fat: 8),
                        amount: "1 bar")
        let entries = UsualBook.entries(for: bar, meal: .snack)
        #expect(entries.count == 1)
        #expect(entries.first?.proteinG == 20)
        #expect(entries.first?.amount == "1 bar")
        #expect(entries.first?.detail == "Snack · From your usuals")
    }
}

struct UsualDraftTests {
    @Test func needsANameAndCalories() {
        var draft = UsualDraft()
        #expect(draft.problem == "Give it a name.")
        draft.name = "Toast"
        #expect(draft.problem == "Add the calories.")
        draft.kcal = 9_000
        #expect(draft.problem != nil)
        draft.kcal = 180
        #expect(draft.problem == nil)
        draft.kcal = 0  // black coffee
        #expect(draft.problem == nil)
    }

    @Test func combosNeedTwoPartsAndAddUp() {
        var draft = UsualDraft()
        draft.name = "Breakfast"
        draft.kind = .combo
        draft.parts = [UsualPart(name: "Porridge", kcal: 380, proteinG: 12)]
        #expect(draft.problem != nil)
        draft.parts.append(UsualPart(name: "Flat white", kcal: 110, proteinG: 6))
        #expect(draft.problem == nil)
        let usual = draft.makeUsual()
        #expect(usual.kcal == 490)
        #expect(usual.proteinG == 18)
        #expect(usual.detail == "Porridge + Flat white")
        #expect(usual.parts.count == 2)
    }

    @Test func editingRoundTrips() {
        let original = Usual.samples[5]
        var draft = UsualDraft(original)
        draft.kcal = 220
        draft.apply(to: original)
        #expect(original.kcal == 220)
        #expect(original.name == "Protein bar")
        #expect(original.detail == "Barcode · 1 bar")
    }
}

struct UsualFromEntryTests {
    @Test func savesALoggedEntryAndUpdatesByName() throws {
        let entry = FoodLogEntry(name: "Chicken wrap", kcal: 540, proteinG: 38, meal: "lunch", source: "Photo estimate")
        entry.amount = "1 portion"
        let usual = try #require(UsualBook.save(entry: entry, into: []))
        #expect(usual.kind == .meal)
        #expect(usual.detail == "Photo estimate · 1 portion")
        #expect(usual.proteinG == 38)

        let snack = FoodLogEntry(name: "chicken WRAP", kcal: 500, meal: "snack", source: "Search")
        #expect(UsualBook.save(entry: snack, into: [usual]) == nil)
        #expect(usual.kcal == 500)
    }
}
