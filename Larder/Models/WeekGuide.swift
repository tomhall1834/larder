import Foundation

/// Steers "Plan my week" (LARD-79): ingredients to use or avoid this week, styles, and a note.
/// Uses and styles are preferences that weight the choice; avoids are hard rules.
struct WeekGuide: Codable, Equatable, Hashable, Sendable {
    var use: [String] = []
    var avoid: [String] = []
    var styles: Set<GuideStyle> = []
    /// Free text, passed to Claude as it is: "What are you after this week?" (Tommy, 11/12).
    var note = ""
    static let maxNote = 1_000
    // The question cards (LARD-84). Nil means no preference.
    /// Meat, fish and other proteins wanted or left out (LARD-86).
    var wanted: Set<Protein>?
    var leftOut: Set<Protein>?
    var lighter: Lighter?
    var fishNights: FishNights?
    var veggie: VeggieAmount?
    var weeknights: Weeknights?
    var weekends: Weekends?
    var shop: ShopSize?

    var isEmpty: Bool {
        use.isEmpty && avoid.isEmpty && styles.isEmpty && note.trimmingCharacters(in: .whitespaces).isEmpty
            && wanted?.isEmpty != false && leftOut?.isEmpty != false
            && lighter == nil && fishNights == nil && veggie == nil && weeknights == nil && weekends == nil && shop == nil
    }

    /// The answers in a few words, for "Remembered from last time".
    var summary: [String] {
        var parts: [String] = []
        if let lighter { parts.append(lighter.title) }
        parts += GuideStyle.allCases.filter(styles.contains).map(\.title)
        parts += Protein.allCases.filter { wanted?.contains($0) == true }.map(\.title)
        parts += Protein.allCases.filter { leftOut?.contains($0) == true }.map { "No " + $0.title.lowercased() }
        if let fishNights { parts.append(fishNights.summary) }
        if let veggie { parts.append(veggie.summary) }
        if let weeknights { parts.append(weeknights.summary) }
        if let weekends { parts.append(weekends.summary) }
        if let shop { parts.append(shop.summary) }
        if !avoid.isEmpty { parts.append("No " + avoid.joined(separator: ", ").lowercased()) }
        return parts
    }

    /// Answers saved as styles before the cards (LARD-84) become answers.
    func movingStylesToAnswers() -> WeekGuide {
        var guide = self
        if guide.styles.remove(.light) != nil { guide.lighter = guide.lighter ?? .allWeek }
        if guide.styles.remove(.quick) != nil { guide.weeknights = guide.weeknights ?? .quick }
        if guide.styles.remove(.veggie) != nil { guide.veggie = guide.veggie ?? .mostly }
        return guide
    }

    /// This guide plus anything in `other` it doesn't have.
    func merging(_ other: WeekGuide) -> WeekGuide {
        var merged = self
        for term in other.use where !merged.use.contains(where: { Self.same($0, term) }) { merged.use.append(term) }
        for term in other.avoid where !merged.avoid.contains(where: { Self.same($0, term) }) { merged.avoid.append(term) }
        merged.styles.formUnion(other.styles)
        if merged.note.isEmpty { merged.note = other.note }
        merged.wanted = merged.wanted ?? other.wanted
        merged.leftOut = merged.leftOut ?? other.leftOut
        merged.lighter = merged.lighter ?? other.lighter
        merged.fishNights = merged.fishNights ?? other.fishNights
        merged.veggie = merged.veggie ?? other.veggie
        merged.weeknights = merged.weeknights ?? other.weeknights
        merged.weekends = merged.weekends ?? other.weekends
        merged.shop = merged.shop ?? other.shop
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

    enum ProteinChoice { case either, wanted, leftOut }

    func choice(_ protein: Protein) -> ProteinChoice {
        if wanted?.contains(protein) == true { return .wanted }
        return leftOut?.contains(protein) == true ? .leftOut : .either
    }

    /// Tap once for yes please, again to leave it out, again for either.
    mutating func cycle(_ protein: Protein) {
        switch choice(protein) {
        case .either: wanted = (wanted ?? []).union([protein])
        case .wanted:
            wanted?.remove(protein)
            leftOut = (leftOut ?? []).union([protein])
        case .leftOut: leftOut?.remove(protein)
        }
    }

    // MARK: Matching

    /// True if the recipe has anything to avoid in its title, pitch, ingredients, things to buy,
    /// or the pantry items it uses. Hard rule: these are never drafted or offered.
    func avoids(_ recipe: Recipe, pantry: [PantryItem]) -> Bool {
        let terms = avoid + (leftOut ?? []).flatMap(\.keywords)
        guard !terms.isEmpty else { return false }
        let text = Self.words(of: recipe, pantry: pantry)
        return terms.contains { Self.mentions(text, $0) }
    }

    /// Extra weight for using a wanted ingredient or matching a style. Small next to "liked" or
    /// "uses stock that goes off tomorrow", so it steers rather than overrides.
    func bonus(_ recipe: Recipe, pantry: [PantryItem]) -> Double {
        guard !use.isEmpty || !styles.isEmpty || wanted?.isEmpty == false || lighter != nil || weeknights != nil || veggie != nil else { return 0 }
        let text = Self.words(of: recipe, pantry: pantry)
        let uses = use.filter { Self.mentions(text, $0) }.count
        let matched = styles.filter { $0.matches(recipe, text: text) }.count
        var answers = (wanted ?? []).filter { protein in protein.keywords.contains { Self.mentions(text, $0) } }.count
        if lighter != nil, GuideStyle.light.matches(recipe, text: text) { answers += 1 }
        if weeknights == .quick, GuideStyle.quick.matches(recipe, text: text) { answers += 1 }
        if veggie != nil, GuideStyle.veggie.matches(recipe, text: text) { answers += 1 }
        return Double(uses) * 1.0 + Double(matched + answers) * 0.8
    }

    /// The lines for Claude's gap request.
    var promptLines: [String] {
        var lines: [String] = []
        if !use.isEmpty { lines.append("Use these if you can: " + use.joined(separator: ", ")) }
        if !avoid.isEmpty { lines.append("Never use, not even a little: " + avoid.joined(separator: ", ")) }
        let yes = Protein.allCases.filter { wanted?.contains($0) == true }
        if !yes.isEmpty { lines.append("Fancied this week, so include each at least once if you can: " + yes.map(\.promptText).joined(separator: ", ")) }
        let no = Protein.allCases.filter { leftOut?.contains($0) == true }
        if !no.isEmpty { lines.append("Never use, not even a little: " + no.map(\.promptText).joined(separator: ", ")) }
        if !styles.isEmpty {
            lines.append("Styles wanted, across the week: " + GuideStyle.allCases.filter(styles.contains).map(\.promptText).joined(separator: ", "))
        }
        lines += [lighter?.promptText, fishNights?.promptText, veggie?.promptText,
                  weeknights?.promptText, weekends?.promptText, shop?.promptText].compactMap { $0 }
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        // Their own words (Tommy, 11/12): followed closely, after the never-use lists.
        if !note.isEmpty {
            lines.append("In their own words, this week they're after: \"\(note.prefix(WeekGuide.maxNote))\" Follow this closely. Only the never-use items come before it.")
        }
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
    case thai, italian, mexican, indian, chinese, japanese, korean, vietnamese, mediterranean, greek,
         middleEastern, spanish, french, british, american, caribbean
    case comfort, onePot, traybake, pasta, curry, stirFry, soups, salads, roasts, pies, slowCooker
    case quick, light, veggie

    /// The cuisine chips on the question card, then the kinds of meal.
    static let cuisines: [GuideStyle] = [.british, .italian, .indian, .thai, .chinese, .japanese, .korean, .vietnamese,
                                         .mexican, .american, .mediterranean, .greek, .spanish, .french,
                                         .middleEastern, .caribbean]
    static let kinds: [GuideStyle] = [.comfort, .onePot, .traybake, .pasta, .curry, .stirFry, .soups, .salads,
                                      .roasts, .pies, .slowCooker]

    var id: Self { self }

    var title: String {
        switch self {
        case .thai: "Thai"
        case .italian: "Italian"
        case .mexican: "Mexican"
        case .indian: "Indian"
        case .chinese: "Chinese"
        case .japanese: "Japanese"
        case .korean: "Korean"
        case .vietnamese: "Vietnamese"
        case .mediterranean: "Mediterranean"
        case .greek: "Greek"
        case .middleEastern: "Middle Eastern"
        case .spanish: "Spanish"
        case .french: "French"
        case .british: "British"
        case .american: "American"
        case .caribbean: "Caribbean"
        case .comfort: "Comfort food"
        case .onePot: "One-pot"
        case .traybake: "Traybakes"
        case .pasta: "Pasta"
        case .curry: "Curries"
        case .stirFry: "Stir-fries"
        case .soups: "Soups and stews"
        case .salads: "Salads and bowls"
        case .roasts: "Roasts"
        case .pies: "Pies and bakes"
        case .slowCooker: "Slow cooker"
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
        case .onePot: "one-pot meals"
        case .slowCooker: "slow cooker meals"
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
        case .chinese: ["chow mein", "kung pao", "sweet and sour", "fried rice", "char siu", "hoisin", "chinese"]
        case .japanese: ["teriyaki", "katsu", "ramen", "miso", "sushi", "udon", "japanese"]
        case .korean: ["gochujang", "kimchi", "bibimbap", "bulgogi", "korean"]
        case .vietnamese: ["pho", "banh mi", "vietnamese"]
        case .mediterranean: ["mediterranean", "couscous", "halloumi", "olive", "orzo"]
        case .greek: ["greek", "souvlaki", "moussaka", "tzatziki", "feta", "gyro"]
        case .middleEastern: ["shawarma", "falafel", "hummus", "harissa", "tagine", "shakshuka"]
        case .spanish: ["paella", "chorizo", "spanish", "patatas"]
        case .french: ["french", "gratin", "cassoulet", "ratatouille", "coq au vin"]
        case .british: ["pie", "mash", "hotpot", "cottage", "shepherd", "bangers", "roast", "british"]
        case .american: ["burger", "mac and cheese", "bbq", "barbecue", "american"]
        case .caribbean: ["jerk", "caribbean", "plantain"]
        case .onePot: ["one pot", "one pan"]
        case .traybake: ["traybake", "tray bake"]
        case .pasta: ["pasta", "penne", "spaghetti", "gnocchi", "lasagne", "orzo"]
        case .curry: ["curry", "dal", "dhal", "tikka", "masala", "korma"]
        case .stirFry: ["stir fry", "chow mein", "noodle"]
        case .soups: ["soup", "stew", "casserole", "broth"]
        case .salads: ["salad", "bowl", "poke"]
        case .roasts: ["roast"]
        case .pies: ["pie", "bake", "gratin", "crumble"]
        case .slowCooker: ["slow cooker", "slow cooked", "casserole"]
        case .quick, .light, .veggie: []
        }
    }

    func matches(_ recipe: Recipe, text: String) -> Bool {
        switch self {
        case .quick: return (recipe.minutes ?? .max) <= 30
        case .light:
            return (recipe.kcalPerServing.map { $0 <= 500 } ?? false)
                || ["salad", "soup", "poke", "light"].contains { WeekGuide.mentions(text, $0) }
        case .veggie: return !Protein.meatAndFish.contains { WeekGuide.mentions(text, $0) }
        default: return keywords.contains { WeekGuide.mentions(text, $0) }
        }
    }
}

/// Meat, fish and other proteins to ask for or leave out (LARD-86).
enum Protein: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case chicken, beef, pork, lamb, turkey, sausages, bacon
    case salmon, whiteFish, tuna, prawns
    case eggs, cheese, tofu, pulses

    var id: Self { self }

    static let meats: [Protein] = [.chicken, .beef, .pork, .lamb, .turkey, .sausages, .bacon]
    static let fish: [Protein] = [.salmon, .whiteFish, .tuna, .prawns]
    static let others: [Protein] = [.eggs, .cheese, .tofu, .pulses]
    /// Words that mean a meal isn't vegetarian.
    static let meatAndFish = (meats + fish).flatMap(\.keywords) + ["mince", "duck", "fish", "anchovy"]

    var title: String {
        switch self {
        case .whiteFish: "White fish"
        case .cheese: "Halloumi or paneer"
        case .pulses: "Beans and lentils"
        default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }

    var promptText: String {
        switch self {
        case .whiteFish: "white fish (cod, haddock, hake and the like)"
        case .cheese: "halloumi or paneer"
        case .pulses: "beans and lentils"
        case .prawns: "prawns and other shellfish"
        default: title.lowercased()
        }
    }

    var keywords: [String] {
        switch self {
        case .chicken: ["chicken"]
        case .beef: ["beef", "steak", "bolognese", "burger"]
        case .pork: ["pork", "gammon", "ham", "chorizo"]
        case .lamb: ["lamb"]
        case .turkey: ["turkey"]
        case .sausages: ["sausage", "banger"]
        case .bacon: ["bacon", "pancetta"]
        case .salmon: ["salmon"]
        case .whiteFish: ["cod", "haddock", "hake", "pollock", "sea bass", "white fish", "fish finger", "fishcake"]
        case .tuna: ["tuna"]
        case .prawns: ["prawn", "shrimp", "seafood", "mussel"]
        case .eggs: ["egg", "omelette", "frittata"]
        case .cheese: ["halloumi", "paneer"]
        case .tofu: ["tofu", "tempeh"]
        case .pulses: ["lentil", "chickpea", "dal", "dhal", "black bean", "kidney bean", "butter bean", "cannellini bean", "baked bean"]
        }
    }
}

/// An answer on one of the question cards (LARD-84).
protocol WeekAnswer: CaseIterable, Hashable, Codable, Sendable {
    var title: String { get }
    var summary: String { get }
    var promptText: String { get }
}

extension WeekAnswer {
    var summary: String { title }
}

/// How light to keep the week. About the meals only: nobody's calorie target changes.
enum Lighter: String, WeekAnswer {
    case someMeals, allWeek

    var title: String {
        switch self {
        case .someMeals: "A few lighter meals"
        case .allWeek: "Lighter all week"
        }
    }

    var promptText: String {
        switch self {
        case .someMeals: "Make two or three of the dinners lighter ones, about 400 to 550 kcal a serving, and still filling."
        case .allWeek: "Keep meals lighter: about 400 to 550 kcal a serving for dinner and 300 to 450 for lunch. Still filling, with plenty of vegetables and protein; never skimpy."
        }
    }
}

enum FishNights: String, WeekAnswer {
    case none, one, two

    var title: String {
        switch self {
        case .none: "No fish"
        case .one: "One fish night"
        case .two: "Two fish nights"
        }
    }

    var promptText: String {
        switch self {
        case .none: "No fish or seafood this week."
        case .one: "Include one fish dinner."
        case .two: "Include two fish dinners."
        }
    }
}

enum VeggieAmount: String, WeekAnswer {
    case couple, mostly, all

    var title: String {
        switch self {
        case .couple: "A couple of veggie dinners"
        case .mostly: "Mostly veggie"
        case .all: "All veggie"
        }
    }

    var promptText: String {
        switch self {
        case .couple: "Include at least two vegetarian dinners."
        case .mostly: "Make most meals vegetarian."
        case .all: "Every meal must be vegetarian: no meat or fish."
        }
    }
}

enum Weeknights: String, WeekAnswer {
    case quick

    var title: String { "30 minutes or less" }
    var summary: String { "Quick weeknights" }
    var promptText: String { "Monday to Friday dinners take 30 minutes or less." }
}

enum Weekends: String, WeekAnswer {
    case ambitious, easy

    var title: String {
        switch self {
        case .ambitious: "Something to get stuck into"
        case .easy: "Keep it easy"
        }
    }

    var summary: String {
        switch self {
        case .ambitious: "Proper weekend cooking"
        case .easy: "Easy weekends"
        }
    }

    var promptText: String {
        switch self {
        case .ambitious: "Make a Saturday or Sunday dinner something more ambitious, that can take longer."
        case .easy: "Keep Saturday and Sunday meals easy."
        }
    }
}

enum ShopSize: String, WeekAnswer {
    case small, variety

    var title: String {
        switch self {
        case .small: "Keep it small"
        case .variety: "Buy more for variety"
        }
    }

    var summary: String {
        switch self {
        case .small: "Small shop"
        case .variety: "Variety over a small shop"
        }
    }

    var promptText: String {
        switch self {
        case .small: "Keep the shop as small as you can: for seven dinners, no more than about 10 different things to buy."
        case .variety: "Variety matters more than a small shop: up to about 25 different things to buy is fine, still without waste."
        }
    }
}
