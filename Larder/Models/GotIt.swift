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

/// "Use … instead" (LARD-100): a recipe asks for chicken thighs and there's chicken breast in.
extension GotIt {
    private static let generic: Set<String> = ["fresh", "frozen", "tinned", "tin", "can", "dried", "large", "small",
                                               "of", "and", "with", "the", "free", "range", "boneless", "skinless",
                                               "sliced", "chopped", "whole", "semi", "skimmed", "pack", "bag", "red",
                                               "green", "white", "baby", "mini", "full", "fat", "low"]

    /// Larder items that could stand in: they share a main word ("chicken"), but aren't already a match.
    static func similar(_ name: String, in pantry: [PantryItem]) -> [PantryItem] {
        let words = Set(RecipeMatching.normalised(name).split(separator: " ").map(String.init)).subtracting(generic)
        guard !words.isEmpty else { return [] }
        let exact = RecipeMatching.match(Ingredient(name: name), in: pantry)
        var seen = Set<String>()
        return PantrySorting.sorted(pantry).filter { item in
            guard item.id != exact?.id else { return false }
            let theirs = Set(RecipeMatching.normalised(item.name).split(separator: " ").map(String.init)).subtracting(generic)
            return !theirs.isDisjoint(with: words) && seen.insert(RecipeMatching.normalised(item.name)).inserted
        }
    }

    /// The recipe using `item` where it asked for `name`.
    static func substitute(_ name: String, with item: PantryItem, in recipe: Recipe) -> Recipe {
        if recipe.isOutline { return outline(recipe, using: item, for: name) }
        var copy = recipe
        let key = RecipeMatching.normalised(name)
        for index in copy.ingredients.indices where RecipeMatching.normalised(copy.ingredients[index].name) == key {
            copy.ingredients[index].name = item.name
            copy.ingredients[index].pantryID = item.id
        }
        return copy
    }
}
