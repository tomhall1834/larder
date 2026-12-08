import Foundation

/// The spice rack (LARD-140): salt, pepper, oils, dried herbs and spices, tracked by status
/// (Have, Low, Out) rather than quantity. Pure, so it's tested.
enum SpiceRack {
    /// The first-time "Which of these do you keep?" list.
    static let common: [String] = [
        "Salt", "Black pepper", "Olive oil", "Vegetable oil", "Soy sauce", "Vinegar", "Stock cubes",
        "Plain flour", "Sugar", "Dried oregano", "Mixed herbs", "Ground cumin", "Paprika", "Chilli flakes",
        "Turmeric", "Ground cinnamon", "Garam masala", "Bay leaves", "Garlic granules",
    ]

    /// One staple a recipe uses, for its "Check you have" group.
    struct Check: Identifiable, Equatable, Sendable {
        var id: String { ingredient.name }
        let ingredient: Ingredient
        /// The rack's item for it, if it's in the rack.
        let item: PantryItem?

        /// Marked Have: not asked about again until it's marked Low (LARD-140).
        var isSettled: Bool { item?.staple == .have }
    }

    /// The staples among a recipe's ingredients: ones Claude marked as staples, and ones that are
    /// in the rack. Leftovers and batch portions (marked staple so they aren't bought) are left out.
    static func checks(_ ingredients: [Ingredient], pantry: [PantryItem]) -> [Check] {
        let rack = pantry.filter(\.isStaple)
        var seen = Set<String>()
        return ingredients.compactMap { ingredient in
            guard !isPlanned(ingredient) else { return nil }
            let item = RecipeMatching.candidates(ingredient, in: rack).first
                ?? rack.first { $0.staple == .out && matches(ingredient, $0) }
            guard ingredient.isStaple || item != nil,
                  seen.insert(RecipeMatching.normalised(ingredient.name)).inserted else { return nil }
            return Check(ingredient: ingredient, item: item)
        }
    }

    /// The rack items a cooked recipe used, for "Anything running low?".
    static func used(_ ingredients: [Ingredient], pantry: [PantryItem]) -> [PantryItem] {
        var seen = Set<UUID>()
        return checks(ingredients, pantry: pantry).compactMap(\.item).filter { seen.insert($0.id).inserted }
    }

    /// A leftover portion or a batch from the freezer, not a real staple.
    private static func isPlanned(_ ingredient: Ingredient) -> Bool {
        (ingredient.pantryID != nil && ingredient.isStaple) || ingredient.name.hasPrefix("Leftover ")
    }

    /// Name match against an Out item (which `RecipeMatching.candidates` skips on purpose).
    private static func matches(_ ingredient: Ingredient, _ item: PantryItem) -> Bool {
        RecipeMatching.candidates(ingredient, in: [PantryItem(name: item.name, location: item.location)]).isEmpty == false
    }
}
