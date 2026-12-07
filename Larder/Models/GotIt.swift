import Foundation

/// "Got it" (LARD-97): something a recipe says to buy is already in, because it was bought and
/// never scanned. Tapping it adds it to the larder with the amount the recipe needs, so the meal,
/// Plan my week and the shopping list all count it as in. Pure, so it's tested.
enum GotIt {
    /// The larder item for a thing to buy. Amount and name come from the recipe's ingredient when
    /// it has one (scaled to the servings); a short idea's "buy" names have no amount, so one of it.
    static func pantryItem(_ name: String, recipe: Recipe? = nil, servings: Int? = nil, now: Date = .now) -> PantryItem {
        let key = RecipeMatching.normalised(name)
        let ingredients = recipe.map { recipe in
            servings.map { recipe.ingredients(forServings: $0) } ?? recipe.ingredients
        } ?? []
        let ingredient = ingredients.first { RecipeMatching.normalised($0.name) == key }
        let title = ingredient?.name ?? name.prefix(1).uppercased() + name.dropFirst()
        var item = ShoppingItem(name: title, quantity: ingredient?.quantity, unit: ingredient?.unit ?? "count",
                                aisle: ShoppingAisle.classify(title)).pantryItem(now: now)
        item.source = .manual
        return item
    }

    /// A short idea no longer needs buying what's now in: it uses it instead.
    static func outline(_ recipe: Recipe, using item: PantryItem, for name: String) -> Recipe {
        guard recipe.isOutline else { return recipe }
        var copy = recipe
        let key = RecipeMatching.normalised(name)
        copy.toBuy = recipe.toBuy?.filter { RecipeMatching.normalised($0) != key }
        copy.usesPantryIDs = (recipe.usesPantryIDs ?? []) + [item.id]
        return copy
    }
}
