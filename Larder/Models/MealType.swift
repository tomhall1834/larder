import Foundation

/// What a recipe is good for (LARD-79). A recipe can be more than one: an omelette is breakfast,
/// lunch or dinner. Raw values are stored, so never rename them.
enum MealType: String, Codable, CaseIterable, Identifiable, Sendable {
    case breakfast, lunch, dinner, snack

    var id: Self { self }
    var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// From Claude or the store: known words only, in order, once each.
    static func parse(_ values: [String]) -> [MealType] {
        var seen = Set<MealType>()
        return values.compactMap { MealType(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) }
            .filter { seen.insert($0).inserted }
    }
}

/// Meal types for recipes made before Claude was asked for them (LARD-79), from the title and
/// pitch. Rules, not a Claude call: free, instant and tested. Unknown dishes count as lunch or dinner.
enum MealTypeRules {
    private static let breakfastOnly = ["pancake", "porridge", "granola", "muesli", "overnight oats", "oats",
                                        "waffle", "french toast", "crumpet", "croissant", "full english",
                                        "fry up", "fry-up", "breakfast", "smoothie", "bircher", "kedgeree",
                                        "bacon butty", "bacon sandwich", "yoghurt bowl", "yogurt bowl"]
    // Not "traybake", "dip" or "flatbread": too often a main ("salmon traybake").
    private static let snacks = ["cake", "cookie", "biscuit", "brownie", "flapjack", "scone", "bread", "loaf",
                                 "focaccia", "sourdough", "energy ball", "muffin", "shortbread"]
    private static let lunchOnly = ["sandwich", "wrap", "toastie", "panini", "bagel", "baguette", "sarnie"]
    private static let eggs = ["omelette", "frittata", "shakshuka", "scrambled", "poached egg", "boiled egg",
                               "eggs benedict", "baked eggs", "huevos"]
    private static let lunchOrDinner = ["soup", "salad", "jacket potato", "beans on toast", "quesadilla",
                                        "fish cake", "fishcake", "crab cake", "salmon cake", "potato cake"]

    static func guess(_ recipe: Recipe) -> [MealType] {
        guess(title: recipe.title, pitch: recipe.pitch)
    }

    static func guess(title: String, pitch: String? = nil) -> [MealType] {
        // The title decides; the pitch only helps when the title says nothing.
        if let types = match(title) { return types }
        if let pitch, let types = match(pitch) { return types }
        return [.lunch, .dinner]
    }

    private static func match(_ text: String) -> [MealType]? {
        let words = " " + text.lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.letters.inverted.subtracting(CharacterSet(charactersIn: "-")))
            .filter { !$0.isEmpty }
            .joined(separator: " ") + " "
        func has(_ list: [String]) -> Bool {
            list.contains { term in
                // Whole words, and plurals: "pancakes", "sandwiches".
                [" \(term) ", " \(term)s ", " \(term)es "].contains { words.contains($0) }
            }
        }
        if has(eggs) { return [.breakfast, .lunch, .dinner] }
        if has(breakfastOnly) { return [.breakfast] }
        if has(lunchOnly) { return [.lunch] }
        if has(lunchOrDinner) { return [.lunch, .dinner] }
        if has(snacks) { return [.snack] }
        return nil
    }
}
