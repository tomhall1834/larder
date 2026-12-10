import Foundation

/// Leaving ingredients out of a planned meal, and adding to it (Tommy, 10/12). Each change moves
/// the meal's calories and macros a serving by that ingredient's estimate. Pure, so it's tested.
enum RecipeChanges {
    /// Takes an ingredient out. Recipe ones are kept to put back; ones added by hand just go.
    static func leaveOut(_ id: Ingredient.ID, from recipe: Recipe, estimate: Nutrition) -> Recipe {
        guard let index = recipe.ingredients.firstIndex(where: { $0.id == id }) else { return recipe }
        var copy = recipe
        var ingredient = copy.ingredients.remove(at: index)
        ingredient.nutrition = estimate
        if ingredient.added != true {
            ingredient.leftOut = true
            copy.leftOut = (copy.leftOut ?? []) + [ingredient]
        }
        return adjust(copy, by: estimate, sign: -1)
    }

    /// Puts a left-out ingredient back, with its calories.
    static func putBack(_ id: Ingredient.ID, in recipe: Recipe) -> Recipe {
        guard var leftOut = recipe.leftOut, let index = leftOut.firstIndex(where: { $0.id == id }) else { return recipe }
        var copy = recipe
        var ingredient = leftOut.remove(at: index)
        ingredient.leftOut = nil
        copy.leftOut = leftOut.isEmpty ? nil : leftOut
        copy.ingredients.append(ingredient)
        return ingredient.nutrition.map { adjust(copy, by: $0, sign: 1) } ?? copy
    }

    /// Adds an ingredient, for the amounts the recipe is written for.
    static func add(_ ingredient: Ingredient, to recipe: Recipe, estimate: Nutrition) -> Recipe {
        var copy = recipe
        var added = ingredient
        added.added = true
        added.leftOut = nil
        added.nutrition = estimate
        copy.ingredients.append(added)
        return adjust(copy, by: estimate, sign: 1)
    }

    /// An amount typed for the servings on screen, as the amount for the recipe's own servings.
    static func quantity(_ typed: Double, shownFor servings: Int, recipe: Recipe) -> Double {
        guard servings > 0, servings != recipe.servings else { return typed }
        return typed * Double(recipe.servings) / Double(servings)
    }

    /// Moves the per-serving figures by a whole-recipe amount. Never below zero.
    static func adjust(_ recipe: Recipe, by change: Nutrition, sign: Double) -> Recipe {
        var copy = recipe
        let servings = Double(max(recipe.servings, 1))
        func moved(_ value: Double, _ delta: Double) -> Double { max(0, value + sign * delta / servings) }
        if let kcal = recipe.kcalPerServing {
            let value = Int(moved(Double(kcal), change.kcal).rounded())
            copy.kcalPerServing = value > 0 ? value : nil
        }
        copy.proteinG = recipe.proteinG.map { moved($0, change.protein) }
        copy.carbsG = recipe.carbsG.map { moved($0, change.carbs) }
        copy.fatG = recipe.fatG.map { moved($0, change.fat) }
        return copy
    }
}
