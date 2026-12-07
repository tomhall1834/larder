import Foundation

/// The quick-add quiz (LARD-114): tick the drinks and snacks you have most, and each becomes a
/// one-tap usual on Today's Snacks & drinks card. Calories come from the bundled UK CoFID table
/// (Open Government Licence) for an approximate everyday portion; any of them can be edited later.
enum QuickAdd {
    struct Part: Equatable, Sendable {
        var code: String
        var grams: Double
    }

    struct Item: Identifiable, Equatable, Sendable {
        var name: String
        /// e.g. "1 mug".
        var portion: String
        var parts: [Part]
        /// Millilitres of the milk picked at the top (tea, coffee, a glass of milk).
        var milk: Double = 0
        /// Takes the sugar picked at the top.
        var sweetened = false
        var id: String { name }
    }

    struct Category: Identifiable, Sendable {
        var title: String
        var items: [Item]
        var id: String { title }
    }

    /// Milks in CoFID. There's no oat drink in it: search "oat" for a brand instead.
    enum Milk: String, CaseIterable, Identifiable, Sendable {
        case semiSkimmed, skimmed, onePercent, whole, soya

        var id: Self { self }
        var title: String {
            switch self {
            case .semiSkimmed: "Semi-skimmed"
            case .skimmed: "Skimmed"
            case .onePercent: "1%"
            case .whole: "Whole"
            case .soya: "Soya"
            }
        }
        var code: String {
            switch self {
            case .semiSkimmed: "12-313"
            case .skimmed: "12-307"
            case .onePercent: "12-512"
            case .whole: "12-596"
            case .soya: "12-524"
            }
        }
    }

    static let sugarCode = "17-063"
    /// One level teaspoon of white sugar.
    static let gramsPerTeaspoon = 4.0
    static let source = "Quick add"

    private static func item(_ name: String, _ portion: String, _ parts: [(String, Double)], milk: Double = 0,
                             sweetened: Bool = false) -> Item {
        Item(name: name, portion: portion, parts: parts.map { Part(code: $0.0, grams: $0.1) }, milk: milk, sweetened: sweetened)
    }

    // Codes are CoFID 2021 food codes; checked against the bundled file in QuickAddTests.
    static let categories: [Category] = [
        Category(title: "Hot drinks", items: [
            item("Tea with milk", "1 mug", [("17-165", 250)], milk: 30, sweetened: true),
            item("Coffee with milk", "1 mug", [("17-833", 220)], milk: 30, sweetened: true),
            item("Flat white", "1 regular", [("17-833", 30)], milk: 150, sweetened: true),
            item("Latte", "1 regular", [("17-833", 30)], milk: 250, sweetened: true),
            item("Cappuccino", "1 regular", [("17-833", 30)], milk: 170, sweetened: true),
            item("Hot chocolate", "1 mug", [("17-498", 25)], milk: 220),
        ]),
        Category(title: "Cold drinks", items: [
            item("Glass of milk", "1 glass", [], milk: 200),
            item("Orange juice", "1 small glass", [("14-329", 150)]),
            item("Smoothie", "1 bottle", [("17-747", 250)]),
            item("Cola", "1 can", [("17-175", 330)]),
        ]),
        Category(title: "Yoghurt and dairy", items: [
            item("Greek yoghurt", "150 g", [("12-555", 150)]),
            item("Fruit yoghurt, low fat", "1 pot", [("12-380", 125)]),
            item("Fat-free yoghurt", "150 g", [("12-533", 150)]),
            item("Cottage cheese", "100 g", [("12-539", 100)]),
            item("Cheddar", "30 g", [("12-346", 30)]),
            item("Boiled egg", "1 egg", [("12-940", 50)]),
        ]),
        Category(title: "Fruit", items: [
            item("Banana", "1 medium", [("14-318", 110)]),
            item("Apple", "1 medium", [("14-319", 150)]),
            item("Orange", "1 medium", [("14-327", 130)]),
            item("Pear", "1 medium", [("14-321", 160)]),
            item("Grapes", "1 handful", [("14-350", 80)]),
            item("Blueberries", "1 handful", [("14-325", 80)]),
            item("Strawberries", "1 handful", [("14-324", 80)]),
        ]),
        Category(title: "Snacks", items: [
            item("Crisps", "1 bag", [("17-671", 25)]),
            item("Popcorn", "1 small bag", [("17-692", 20)]),
            item("Mixed nuts", "1 handful", [("14-880", 30)]),
            item("Almonds", "1 handful", [("14-896", 30)]),
            item("Cereal bar", "1 bar", [("11-819", 35)]),
            item("Flapjack", "1 piece", [("11-814", 60)]),
            item("Houmous", "2 tbsp", [("13-556", 40)]),
        ]),
        Category(title: "Sweet things", items: [
            item("Milk chocolate", "4 squares", [("17-648", 25)]),
            item("Digestive biscuits", "2 biscuits", [("11-799", 30)]),
            item("Chocolate digestives", "2 biscuits", [("11-807", 34)]),
            item("Chocolate chip cookie", "1 cookie", [("11-815", 40)]),
            item("Croissant", "1 croissant", [("11-988", 60)]),
        ]),
        Category(title: "Toast", items: [
            item("Toast and butter", "1 slice", [("11-1001", 30), ("17-685", 7)]),
            item("Toast and peanut butter", "1 slice", [("11-982", 30), ("14-892", 15)]),
            item("Toast and jam", "1 slice", [("11-1001", 30), ("17-685", 5), ("17-073", 15)]),
        ]),
        Category(title: "Evening drinks", items: [
            item("Red wine", "1 medium glass", [("17-752", 175)]),
            item("White wine", "1 medium glass", [("17-755", 175)]),
            item("Pint of lager", "1 pint", [("17-749", 568)]),
            item("Bottle of beer", "1 bottle", [("17-751", 330)]),
            item("Pint of cider", "1 pint", [("17-224", 568)]),
        ]),
    ]

    static var allCodes: Set<String> {
        Set(categories.flatMap(\.items).flatMap { $0.parts.map(\.code) } + Milk.allCases.map(\.code) + [sugarCode])
    }

    /// An item's calories and macros with the chosen milk and sugar. Missing foods count as nothing.
    static func nutrition(_ item: Item, milk: Milk, sugars: Int, foods: [String: CoFIDFood]) -> Nutrition {
        var parts = item.parts
        if item.milk > 0 { parts.append(Part(code: milk.code, grams: item.milk)) }
        if item.sweetened, sugars > 0 { parts.append(Part(code: sugarCode, grams: Double(sugars) * gramsPerTeaspoon)) }
        return parts.reduce(Nutrition.zero) { total, part in
            guard let food = foods[part.code] else { return total }
            let share = part.grams / 100
            return Nutrition(kcal: total.kcal + Double(food.kcal) * share,
                             protein: total.protein + (food.protein ?? 0) * share,
                             carbs: total.carbs + (food.carbs ?? 0) * share,
                             fat: total.fat + (food.fat ?? 0) * share)
        }
    }

    /// "Semi-skimmed, 1 sugar · 1 mug · Quick add".
    static func detail(_ item: Item, milk: Milk, sugars: Int) -> String {
        var choices: [String] = []
        if item.milk > 0 { choices.append(milk.title) }
        if item.sweetened, sugars > 0 { choices.append(sugars == 1 ? "1 sugar" : "\(sugars) sugars") }
        return [choices.joined(separator: ", "), item.portion, source].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The usuals to save for what was ticked, leaving out any already saved under the same name.
    static func usuals(for picked: [Item], milk: Milk, sugars: Int, foods: [String: CoFIDFood],
                       existing: [Usual], now: Date = .now) -> [Usual] {
        picked.compactMap { item in
            guard UsualBook.matching(item.name, in: existing) == nil else { return nil }
            let usual = Usual(name: item.name, kind: .snack, nutrition: nutrition(item, milk: milk, sugars: sugars, foods: foods),
                              detail: detail(item, milk: milk, sugars: sugars), amount: item.portion, now: now)
            return usual
        }
    }
}

extension UsualBook {
    /// The one-tap buttons on Today's Snacks & drinks card (LARD-114): snacks and drinks, most used
    /// first.
    static func quickAdd(_ usuals: [Usual], limit: Int = 8) -> [Usual] {
        Array(byUse(usuals.filter { $0.kind == .snack }).prefix(limit))
    }
}

extension CoFIDDatabase {
    /// The quiz's foods by code.
    func foods(codes: Set<String>) -> [String: CoFIDFood] {
        Dictionary(all().filter { codes.contains($0.code) }.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
    }
}
