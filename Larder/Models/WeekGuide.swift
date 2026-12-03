import Foundation

/// Steers "Plan my week" (LARD-79): ingredients to use or avoid this week, styles, and a note.
/// Uses and styles are preferences that weight the choice; avoids are hard rules.
struct WeekGuide: Codable, Equatable, Hashable, Sendable {
    var use: [String] = []
    var avoid: [String] = []
    var styles: Set<GuideStyle> = []
    /// Free text, passed to Claude as it is.
    var note = ""

    var isEmpty: Bool { use.isEmpty && avoid.isEmpty && styles.isEmpty && note.trimmingCharacters(in: .whitespaces).isEmpty }

    /// This guide plus anything in `other` it doesn't have.
    func merging(_ other: WeekGuide) -> WeekGuide {
        var merged = self
        for term in other.use where !merged.use.contains(where: { Self.same($0, term) }) { merged.use.append(term) }
        for term in other.avoid where !merged.avoid.contains(where: { Self.same($0, term) }) { merged.avoid.append(term) }
        merged.styles.formUnion(other.styles)
        if merged.note.isEmpty { merged.note = other.note }
        return merged
    }

    /// Adds a typed term, once. Using and avoiding the same thing can't both be on.
    mutating func add(use term: String) {
        let term = Self.tidy(term)
        guard !term.isEmpty, !use.contains(where: { Self.same($0, term) }) else { return }
        avoid.removeAll { Self.same($0, term) }
        use.append(term)
    }

    mutating func add(avoid term: String) {
        let term = Self.tidy(term)
        guard !term.isEmpty, !avoid.contains(where: { Self.same($0, term) }) else { return }
        use.removeAll { Self.same($0, term) }
        avoid.append(term)
    }

    // MARK: Matching

    /// True if the recipe has anything to avoid in its title, pitch, ingredients, things to buy,
    /// or the pantry items it uses. Hard rule: these are never drafted or offered.
    func avoids(_ recipe: Recipe, pantry: [PantryItem]) -> Bool {
        guard !avoid.isEmpty else { return false }
        let text = Self.words(of: recipe, pantry: pantry)
        return avoid.contains { Self.mentions(text, $0) }
    }

    /// Extra weight for using a wanted ingredient or matching a style. Small next to "liked" or
    /// "uses stock that goes off tomorrow", so it steers rather than overrides.
    func bonus(_ recipe: Recipe, pantry: [PantryItem]) -> Double {
        guard !use.isEmpty || !styles.isEmpty else { return 0 }
        let text = Self.words(of: recipe, pantry: pantry)
        let uses = use.filter { Self.mentions(text, $0) }.count
        let matched = styles.filter { $0.matches(recipe, text: text) }.count
        return Double(uses) * 1.0 + Double(matched) * 0.8
    }

    /// The lines for Claude's gap request.
    var promptLines: [String] {
        var lines: [String] = []
        if !use.isEmpty { lines.append("Use these if you can: " + use.joined(separator: ", ")) }
        if !avoid.isEmpty { lines.append("Never use, not even a little: " + avoid.joined(separator: ", ")) }
        if !styles.isEmpty {
            lines.append("Styles wanted, across the week: " + GuideStyle.allCases.filter(styles.contains).map(\.promptText).joined(separator: ", "))
        }
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { lines.append("Also: " + String(note.prefix(200))) }
        return lines
    }

    // MARK: Text

    static func tidy(_ term: String) -> String {
        String(term.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
    }

    static func same(_ a: String, _ b: String) -> Bool { key(a) == key(b) }

    /// Lower case, accents off, and a simple singular, so "Mushrooms" matches "mushroom".
    static func key(_ term: String) -> String {
        term.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
            .map(singular).joined(separator: " ")
    }

    private static func singular(_ word: String) -> String {
        if word.hasSuffix("ies"), word.count > 4 { return String(word.dropLast(3)) + "y" }
        if word.hasSuffix("oes"), word.count > 4 { return String(word.dropLast(2)) }
        if word.hasSuffix("s"), !word.hasSuffix("ss"), word.count > 3 { return String(word.dropLast()) }
        return word
    }

    /// Every word the recipe mentions, as keys, with spaces round each so whole words match.
    static func words(of recipe: Recipe, pantry: [PantryItem]) -> String {
        let used = (recipe.usesPantryIDs ?? []).compactMap { id in pantry.first { $0.id == id }?.name }
        let parts = [recipe.title, recipe.pitch ?? ""] + recipe.ingredients.map(\.name) + (recipe.toBuy ?? []) + used
        return " " + parts.map(key).joined(separator: " ") + " "
    }

    static func mentions(_ text: String, _ term: String) -> Bool {
        let term = key(term)
        return !term.isEmpty && text.contains(" \(term) ")
    }
}

/// Styles to steer the week (LARD-79).
enum GuideStyle: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case thai, italian, mexican, indian, comfort, quick, light, veggie

    var id: Self { self }

    var title: String {
        switch self {
        case .thai: "Thai"
        case .italian: "Italian"
        case .mexican: "Mexican"
        case .indian: "Indian"
        case .comfort: "Comfort food"
        case .quick: "Quick, under 30 min"
        case .light: "Light"
        case .veggie: "Veggie"
        }
    }

    var promptText: String {
        switch self {
        case .quick: "quick (under 30 minutes)"
        case .veggie: "vegetarian"
        case .comfort: "comfort food"
        default: title
        }
    }

    private var keywords: [String] {
        switch self {
        case .thai: ["thai", "green curry", "red curry", "pad", "satay", "lemongrass", "laksa", "tom yum"]
        case .italian: ["pasta", "risotto", "pizza", "lasagne", "gnocchi", "carbonara", "bolognese", "penne", "spaghetti", "italian", "parmesan", "pesto"]
        case .mexican: ["taco", "burrito", "fajita", "enchilada", "quesadilla", "chilli", "salsa", "mexican", "nacho"]
        case .indian: ["curry", "dal", "dhal", "tikka", "masala", "korma", "biryani", "bhaji", "saag", "indian"]
        case .comfort: ["pie", "stew", "casserole", "mash", "crumble", "roast", "bake", "lasagne", "hotpot", "cottage", "shepherd"]
        case .quick, .light, .veggie: []
        }
    }

    private static let meat = ["chicken", "beef", "pork", "lamb", "bacon", "ham", "sausage", "mince", "turkey",
                               "duck", "salmon", "tuna", "cod", "fish", "prawn", "chorizo", "steak", "anchovy", "haddock"]

    func matches(_ recipe: Recipe, text: String) -> Bool {
        switch self {
        case .quick: return (recipe.minutes ?? .max) <= 30
        case .light:
            return (recipe.kcalPerServing.map { $0 <= 500 } ?? false)
                || ["salad", "soup", "poke", "light"].contains { WeekGuide.mentions(text, $0) }
        case .veggie: return !Self.meat.contains { WeekGuide.mentions(text, $0) }
        default: return keywords.contains { WeekGuide.mentions(text, $0) }
        }
    }
}
