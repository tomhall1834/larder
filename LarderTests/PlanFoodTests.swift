import Testing
@testable import Larder

/// Plain foods planned as meals (Tommy, 09/12).
@Suite struct PlanFoodTests {
    private let banana = CoFIDFood(code: "1", name: "Bananas, flesh only", kcal: 95, protein: 1.2, fat: 0.3, carbs: 23.2).candidate

    @Test func aFoodBecomesARecipeWithNothingToCook() {
        let recipe = PlanFood.recipe(banana, quantity: 120, slot: .breakfast)
        #expect(recipe.title == "Bananas, flesh only")
        #expect(recipe.kcalPerServing == 114)
        #expect(recipe.servings == 1)
        #expect(recipe.ingredients.first?.quantity == 120)
        #expect(recipe.ingredients.first?.unit == "g")
        #expect(!recipe.isOutline)
        #expect(recipe.meals == [.breakfast])
        #expect(abs((recipe.carbsG ?? 0) - 27.84) < 0.01)
    }

    @Test func aPortionFoodCountsPortions() {
        let bar = FoodCandidate(name: "Cereal bar", nutrition: Nutrition(kcal: 130, protein: 2, carbs: 20, fat: 4), source: .search)
        let recipe = PlanFood.recipe(bar, quantity: 2, slot: .lunch)
        #expect(recipe.kcalPerServing == 260)
        #expect(recipe.ingredients.first?.unit == "portion")
        #expect(PlanFood.perText(bar) == "130 kcal a portion")
        #expect(PlanFood.perText(banana) == "95 kcal per 100 g")
    }

    @Test func theHouseholdGetsItsShare() {
        let recipe = PlanFood.recipe(banana, quantity: 120, slot: .breakfast)
        let sized = MealServings.sized(recipe, for: .breakfast, household: 2)
        #expect(sized.ingredients.first?.quantity == 240)
        #expect(sized.kcalPerServing == 114)
    }
}
