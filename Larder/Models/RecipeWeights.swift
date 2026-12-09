import Foundation

/// How recipe amounts are shown (Tommy, 09/12): grams or pounds and ounces, never "1 pack".
/// Kept on this phone, like the other display choices.
enum WeightSystem: String, CaseIterable, Identifiable, Sendable {
    case metric
    case imperial

    static let defaultsKey = "weightSystem"
    var id: Self { self }

    /// The segmented control's labels.
    var label: String {
        switch self {
        case .metric: "g"
        case .imperial: "lb"
        }
    }

    var accessibilityName: String {
        switch self {
        case .metric: "Grams"
        case .imperial: "Pounds and ounces"
        }
    }
}

/// Usual UK sizes for things bought in a packet, tin, jar or bag, so a recipe can say "400 g"
/// instead of "1 tin". The first match in the list wins, so the specific names come first.
enum PackWeights {
    struct Size: Equatable {
        var amount: Double
        /// `.g` or `.ml`.
        var unit: PantryUnit
    }

    private static let table: [(keys: [String], size: Size)] = [
        (["baked beans"], Size(amount: 415, unit: .g)),
        (["coconut milk", "coconut cream"], Size(amount: 400, unit: .ml)),
        (["tuna"], Size(amount: 145, unit: .g)),
        (["salmon"], Size(amount: 213, unit: .g)),
        (["sardine", "mackerel"], Size(amount: 120, unit: .g)),
        (["sweetcorn"], Size(amount: 198, unit: .g)),
        (["passata"], Size(amount: 500, unit: .g)),
        (["cherry tomato"], Size(amount: 250, unit: .g)),
        (["tomato", "bean", "chickpea", "lentil", "soup"], Size(amount: 400, unit: .g)),
        (["spinach"], Size(amount: 200, unit: .g)),
        (["rocket"], Size(amount: 60, unit: .g)),
        (["salad", "leaves"], Size(amount: 120, unit: .g)),
        (["mushroom"], Size(amount: 250, unit: .g)),
        (["halloumi", "chorizo"], Size(amount: 225, unit: .g)),
        (["feta"], Size(amount: 200, unit: .g)),
        (["mozzarella"], Size(amount: 125, unit: .g)),
        (["tofu"], Size(amount: 280, unit: .g)),
        (["puff pastry", "shortcrust"], Size(amount: 320, unit: .g)),
        (["filo"], Size(amount: 270, unit: .g)),
        (["gnocchi", "mince"], Size(amount: 500, unit: .g)),
        (["bacon"], Size(amount: 300, unit: .g)),
        (["noodle", "tortellini", "ravioli"], Size(amount: 300, unit: .g)),
        (["pesto", "curry paste"], Size(amount: 190, unit: .g)),
        (["microwave rice", "rice pouch", "pouch"], Size(amount: 250, unit: .g)),
        (["prawn"], Size(amount: 150, unit: .g)),
        (["yoghurt", "yogurt"], Size(amount: 500, unit: .g)),
        (["cream cheese"], Size(amount: 180, unit: .g)),
        (["cream", "crème fraîche", "creme fraiche"], Size(amount: 300, unit: .ml)),
        (["butter"], Size(amount: 250, unit: .g)),
    ]

    /// One pack's usual size, or nil if it isn't known.
    static func size(of name: String) -> Size? {
        let lower = name.lowercased()
        return table.first { $0.keys.contains { lower.contains($0) } }?.size
    }

    /// Whether this ingredient is counted in packs or tins: a "pack" unit (tin, jar, bag...), or a
    /// count of something named as tinned ("Tinned chopped tomatoes, 1").
    static func isPacked(_ ingredient: Ingredient) -> Bool {
        switch PantryUnit(loose: ingredient.unit) {
        case .pack: return true
        case .count:
            let lower = ingredient.name.lowercased()
            return lower.hasPrefix("tinned") || lower.contains("tin of") || lower.hasPrefix("canned")
        default: return false
        }
    }
}

/// Fruit and veg bought whole (Tommy, 09/12): a recipe says "Onions, 2", not "300 g", even when
/// Claude wrote a weight. Usual UK sizes, used to turn grams back into how many.
enum WholeItems {
    private static let table: [(keys: [String], grams: Double)] = [
        (["shallot"], 40),
        (["spring onion"], 15),
        (["onion"], 150),
        (["pepper"], 160),
        (["sweet potato"], 250),
        (["carrot"], 80),
        (["courgette"], 200),
        (["aubergine"], 250),
        (["leek"], 200),
        (["parsnip"], 150),
        (["lemon"], 100),
        (["lime"], 65),
        (["apple"], 150),
        (["banana"], 120),
        (["avocado"], 150),
        (["orange"], 180),
        (["cucumber"], 300),
        (["celery"], 40),
    ]
    /// Whole tomatoes only: not cherry, tinned, chopped, sun-dried, purée or passata.
    private static let tomatoes = ["tomato", "tomatoes", "vine tomatoes", "salad tomatoes", "large tomatoes", "beef tomatoes"]
    /// Words that mean it isn't a whole one: jarred peppers, black pepper, chilli flakes, juice.
    private static let notWhole = ["jar", "roasted", "black pepper", "white pepper", "peppercorn", "cayenne", "flakes",
                                   "powder", "juice", "zest", "frozen", "dried", "puree", "purée", "paste", "sauce",
                                   "chutney", "pickle", "fried onion", "pineapple", "chunks", "pepperoni", "lemongrass", "salt", "sliced", "chopped", "diced", "stir-fry", "mix"]

    /// One's usual weight in grams, or nil if this isn't bought whole.
    static func grams(of name: String) -> Double? {
        let lower = name.lowercased()
        if tomatoes.contains(lower) { return 100 }
        guard !notWhole.contains(where: lower.contains) else { return nil }
        return table.first { $0.keys.contains { lower.contains($0) } }?.grams
    }
}

extension Ingredient {
    /// The line in a recipe: weights in grams or pounds and ounces, packs and tins as their usual
    /// weight, and whole fruit and veg as how many. Anything else (4 eggs, 1 tbsp, 2 slices) reads
    /// as `displayText`.
    func recipeText(_ system: WeightSystem) -> String {
        if let count = wholeCount { return "\(name), \(count.formatted(.number.precision(.fractionLength(0...1))))" }
        guard let quantity, let (amount, isVolume) = metricAmount(quantity) else { return displayText }
        return "\(name), \(RecipeWeights.text(amount, isVolume: isVolume, system: system))"
    }

    /// How many, to the nearest half, for whole fruit and veg written as a weight.
    var wholeCount: Double? {
        guard let quantity, let (dimension, scale) = PantryUnits.measure(unit), dimension == .mass,
              let each = WholeItems.grams(of: name) else { return nil }
        return max(0.5, (quantity * scale / each * 2).rounded() / 2)
    }

    /// Grams or ml, or nil when this isn't a weight or volume we know.
    private func metricAmount(_ quantity: Double) -> (Double, Bool)? {
        if PackWeights.isPacked(self) {
            guard let size = PackWeights.size(of: name) else { return nil }
            return (quantity * size.amount, size.unit == .ml)
        }
        switch PantryUnit(loose: unit) {
        case .g: return (quantity, false)
        case .kg: return (quantity * 1000, false)
        case .ml: return (quantity, true)
        case .l: return (quantity * 1000, true)
        default: return nil
        }
    }
}

enum RecipeWeights {
    static let gramsPerOunce = 28.349_523_125
    /// UK fluid ounce; 20 to the pint.
    static let mlPerFluidOunce = 28.413_062_5

    /// "400 g", "1.2 kg", "14 oz", "1 lb 2 oz", "250 ml", "10 fl oz", "1.5 pints".
    static func text(_ amount: Double, isVolume: Bool, system: WeightSystem) -> String {
        switch (system, isVolume) {
        case (.metric, false): return metric(amount, small: "g", large: "kg")
        case (.metric, true): return metric(amount, small: "ml", large: "l")
        case (.imperial, false): return ounces(amount / gramsPerOunce)
        case (.imperial, true): return fluidOunces(amount / mlPerFluidOunce)
        }
    }

    private static func metric(_ amount: Double, small: String, large: String) -> String {
        if amount >= 1000 {
            let big = (amount / 100).rounded() / 10
            return "\(big.formatted(.number.precision(.fractionLength(0...1)))) \(large)"
        }
        let step = amount >= 100 ? 5.0 : 1.0
        let rounded = max(step, (amount / step).rounded() * step)
        return "\(rounded.formatted(.number.precision(.fractionLength(0)))) \(small)"
    }

    private static func ounces(_ oz: Double) -> String {
        if oz < 16 {
            // Quarter ounces for a little, half ounces up to 4, whole ounces after.
            let step = oz < 1 ? 0.25 : oz < 4 ? 0.5 : 1
            let rounded = max(step, (oz / step).rounded() * step)
            if rounded < 16 { return "\(rounded.formatted(.number.precision(.fractionLength(0...2)))) oz" }
        }
        let totalOunces = Int(oz.rounded())
        let pounds = totalOunces / 16
        let rest = totalOunces % 16
        return rest == 0 ? "\(pounds) lb" : "\(pounds) lb \(rest) oz"
    }

    private static func fluidOunces(_ floz: Double) -> String {
        if floz < 20 {
            let step = floz < 1 ? 0.25 : floz < 4 ? 0.5 : 1
            let rounded = max(step, (floz / step).rounded() * step)
            if rounded < 20 { return "\(rounded.formatted(.number.precision(.fractionLength(0...2)))) fl oz" }
        }
        let pints = (floz / 20 * 4).rounded() / 4
        return "\(pints.formatted(.number.precision(.fractionLength(0...2)))) \(pints == 1 ? "pint" : "pints")"
    }
}
