import Foundation
import Testing
@testable import Larder

/// Leaving ingredients out of a planned meal and adding them (Tommy, 10/12).
@MainActor
struct RecipeChangesTests {
    private let wraps = Ingredient(name: "Tortilla wraps", quantity: 4, unit: "count")
    private let chicken = Ingredient(name: "Chicken breast", quantity: 300, unit: "g")
    private var fajitas: Recipe {
        Recipe(title: "Chicken fajitas", kcalPerServing: 650, servings: 2, ingredients: [chicken, wraps],
               method: ["Cook."], proteinG: 45, carbsG: 60, fatG: 20)
    }
    private let wrapsEstimate = Nutrition(kcal: 440, protein: 12, carbs: 72, fat: 10)

    @Test func leavingOutTakesItsShareOffEachServing() {
        let changed = RecipeChanges.leaveOut(wraps.id, from: fajitas, estimate: wrapsEstimate)
        #expect(changed.ingredients.map(\.name) == ["Chicken breast"])
        #expect(changed.kcalPerServing == 430)
        #expect(changed.proteinG == 39)
        #expect(changed.carbsG == 24)
        #expect(changed.fatG == 15)
        #expect(changed.leftOut?.map(\.name) == ["Tortilla wraps"])
        #expect(changed.leftOut?.first?.kcal == 440)
    }

    @Test func puttingBackRestoresTheCalories() {
        let out = RecipeChanges.leaveOut(wraps.id, from: fajitas, estimate: wrapsEstimate)
        let back = RecipeChanges.putBack(wraps.id, in: out)
        #expect(back.leftOut == nil)
        #expect(back.ingredients.map(\.name) == ["Chicken breast", "Tortilla wraps"])
        #expect(back.kcalPerServing == 650)
        #expect(back.carbsG == 60)
    }

    @Test func addingPutsItsShareOnAndRemovingItJustGoes() {
        let cheese = Ingredient(name: "Cheddar", quantity: 60, unit: "g")
        let added = RecipeChanges.add(cheese, to: fajitas, estimate: Nutrition(kcal: 250, protein: 15, carbs: 0, fat: 21))
        #expect(added.kcalPerServing == 775)
        #expect(added.ingredients.last?.added == true)
        let removed = RecipeChanges.leaveOut(cheese.id, from: added, estimate: added.ingredients.last!.nutrition!)
        #expect(removed.kcalPerServing == 650)
        #expect(removed.leftOut == nil)
    }

    @Test func neverGoesBelowZero() {
        let changed = RecipeChanges.leaveOut(wraps.id, from: fajitas, estimate: Nutrition(kcal: 5_000, protein: 500, carbs: 500, fat: 500))
        #expect(changed.kcalPerServing == nil)
        #expect(changed.proteinG == 0)
    }

    @Test func typedAmountIsForTheServingsShown() {
        #expect(RecipeChanges.quantity(30, shownFor: 1, recipe: fajitas) == 60)
        #expect(RecipeChanges.quantity(30, shownFor: 2, recipe: fajitas) == 30)
    }

    @Test func estimateReplyIsChecked() throws {
        let nutrition = try IngredientNutritionParser.parse(#"{"kcal":440,"protein_g":12,"carbs_g":72,"fat_g":10,"confidence":"medium"}"#)
        #expect(nutrition == wrapsEstimate)
        #expect(throws: PhotoEstimateError.unreadable) { try IngredientNutritionParser.parse(#"{"kcal":-5}"#) }
        #expect(throws: PhotoEstimateError.unreadable) { try IngredientNutritionParser.parse("not json") }
    }

    @Test func leftOutIngredientsAreSavedWithTheMeal() throws {
        let store = HouseholdStore(kind: .inMemory)
        try store.addToPlan(fajitas, on: .now)
        let planned = try #require(store.plan.first?.recipe)
        try store.updateRecipe(RecipeChanges.leaveOut(wraps.id, from: planned, estimate: wrapsEstimate))
        let saved = try #require(store.plan.first?.recipe)
        #expect(saved.ingredients.map(\.name) == ["Chicken breast"])
        #expect(saved.leftOut?.map(\.name) == ["Tortilla wraps"])
        #expect(saved.kcalPerServing == 430)
    }
}
