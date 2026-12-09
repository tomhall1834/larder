import Foundation

/// How many a planned meal is for. Lunch is for one by default, as it's usually eaten apart
/// (Tommy, 09/12); breakfast and dinner are for the household.
enum MealServings {
    static func servings(for slot: MealSlot, household: Int) -> Int {
        slot == .lunch ? 1 : household
    }

    /// The recipe at the slot's servings: a scaled copy with a new id, so the meal as planned
    /// before keeps its amounts, or the recipe itself if it already fits.
    static func sized(_ recipe: Recipe, for slot: MealSlot, household: Int) -> Recipe {
        let want = servings(for: slot, household: household)
        guard want > 0, recipe.servings != want, !Leftovers.isLeftover(recipe) else { return recipe }
        var copy = recipe
        copy.ingredients = recipe.ingredients(forServings: want)
        copy.servings = want
        copy.id = UUID()
        return copy
    }
}
