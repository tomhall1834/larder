import Foundation

/// Unit conversion between recipe amounts and pantry amounts.
enum PantryUnits {
    enum Dimension: Equatable { case mass, volume, count, pack, portion }

    /// The dimension a unit measures and its size in the base unit (g or ml).
    /// Nil for units we can't compare (tbsp, pinch, sheet...).
    static func measure(_ unitText: String) -> (Dimension, Double)? {
        switch unitText.trimmingCharacters(in: .whitespaces).lowercased() {
        case "cl": return (.volume, 10)
        case "dl": return (.volume, 100)
        default: break
        }
        switch PantryUnit(loose: unitText) {
        case .g: return (.mass, 1)
        case .kg: return (.mass, 1000)
        case .ml: return (.volume, 1)
        case .l: return (.volume, 1000)
        case .count: return (.count, 1)
        case .pack: return (.pack, 1)
        case .portion: return (.portion, 1)
        case nil: return nil
        }
    }

    /// Converts between two free-text units ("g" → "kg", "sheet" → "sheet"), or nil if they don't compare.
    static func convert(_ quantity: Double, from: String, toText to: String) -> Double? {
        if let (fromDim, fromScale) = measure(from), let (toDim, toScale) = measure(to) {
            return fromDim == toDim ? quantity * fromScale / toScale : nil
        }
        let a = from.trimmingCharacters(in: .whitespaces).lowercased()
        let b = to.trimmingCharacters(in: .whitespaces).lowercased()
        return !a.isEmpty && (a == b || a + "s" == b || a == b + "s") ? quantity : nil
    }

    /// Converts `quantity` in `from` to the pantry unit `to`, or nil if they don't compare.
    static func convert(_ quantity: Double, from: String, to: PantryUnit) -> Double? {
        guard let (fromDim, fromScale) = measure(from), let (toDim, toScale) = measure(to.rawValue),
              fromDim == toDim else { return nil }
        return quantity * fromScale / toScale
    }

    /// "1 sheet", "2 sheets", "2 pinches"; abbreviations (tbsp, tsp) stay as they are.
    static func plural(_ unit: String, _ quantity: Double) -> String {
        let word = unit.trimmingCharacters(in: .whitespaces)
        guard quantity != 1, word.count > 3, word.allSatisfy(\.isLetter), !word.hasSuffix("s"),
              !["tbsp", "tbls"].contains(word.lowercased()) else { return word }
        return word + (word.hasSuffix("ch") || word.hasSuffix("sh") ? "es" : "s")
    }

    /// Rounds scaled amounts sensibly: whole things stay whole-ish (½ allowed), grams to 5.
    static func tidy(_ value: Double, unit: String) -> Double {
        let measured = measure(unit)
        switch measured?.0 {
        case .count, .pack, .portion: return max(0.5, (value * 2).rounded() / 2)
        case .mass, .volume:
            if let scale = measured?.1, scale > 1 {
                // kg and litres: to the nearest 50 g / 50 ml.
                return max(0.05, (value * 20).rounded() / 20)
            }
            let step = value >= 100 ? 5.0 : 1.0
            return max(step, (value / step).rounded() * step)
        case nil: return (value * 4).rounded() / 4
        }
    }
}

/// What "Cooked it" will do to one pantry item.
struct PantryChange: Identifiable, Hashable, Sendable {
    enum Action: Hashable, Sendable {
        /// Take it off the pantry.
        case useUp
        /// Leave this much.
        case reduce(to: Double)
        /// Don't change it.
        case keep
    }

    var item: PantryItem
    /// What the recipe needs, for display ("150 ml", "1 tbsp").
    var usedText: String
    var action: Action
    /// What we worked out; the person can override `action`.
    var suggested: Action
    /// True when the recipe's unit doesn't compare with the pantry's (20 g of a "1 pack" butter).
    var needsCheck: Bool

    var id: UUID { item.id }

    /// The choices on "Cooked it" for this item (LARD-112): all used, what the recipe worked out,
    /// about three quarters, half or a quarter left, or no change. Amounts are tidied to the item's
    /// unit, and the same amount isn't offered twice.
    var options: [(label: String, action: Action)] {
        var result: [(String, Action)] = [("Used it all", .useUp)]
        var amounts: [Double] = []
        func add(_ label: String, _ left: Double) {
            let tidy = PantryUnits.tidy(left, unit: item.unit.rawValue)
            guard tidy < item.quantity, !PantryDeduction.isEmpty(tidy, unit: item.unit),
                  !amounts.contains(tidy) else { return }
            amounts.append(tidy)
            result.append((label.replacingOccurrences(of: "%", with: text(tidy)), .reduce(to: tidy)))
        }
        if case .reduce(let left) = suggested { add("% left (what the recipe used)", left) }
        add("About ¾ left (%)", item.quantity * 0.75)
        add("About half left (%)", item.quantity * 0.5)
        add("About ¼ left (%)", item.quantity * 0.25)
        result.append(("Leave it as it is", .keep))
        return result
    }

    /// A typed amount left, in the item's unit. Nothing or less is "used it all"; the same or more
    /// is "no change".
    func action(left typed: Double) -> Action {
        guard typed.isFinite else { return action }
        if PantryDeduction.isEmpty(typed, unit: item.unit) { return .useUp }
        if typed >= item.quantity { return .keep }
        return .reduce(to: typed)
    }

    func text(_ quantity: Double) -> String {
        var copy = item
        copy.quantity = quantity
        return copy.quantityText
    }
}

/// Works out which pantry items a cooked recipe used, and how much is left. Pure, so it's tested.
enum PantryDeduction {
    /// Below this, an amount counts as used up (floating-point dust, a few grams).
    static func isEmpty(_ quantity: Double, unit: PantryUnit) -> Bool {
        switch unit {
        case .g, .ml: quantity < 5
        case .kg, .l: quantity < 0.005
        case .count, .pack, .portion: quantity < 0.25
        }
    }

    static func changes(for ingredients: [Ingredient], pantry: [PantryItem]) -> [PantryChange] {
        // Several ingredient lines can use the same item (butter for frying and for the sauce).
        var order: [UUID] = []
        var used: [UUID: (item: PantryItem, amount: Double?, texts: [String], comparable: Bool)] = [:]

        for ingredient in ingredients {
            // Staples are tracked by status, never by quantity (LARD-140).
            guard case .have(let item) = RecipeMatching.status(of: ingredient, in: pantry), !item.isStaple else { continue }
            let text = usedText(ingredient)
            let converted = ingredient.quantity.flatMap { PantryUnits.convert($0, from: ingredient.unit, to: item.unit) }
            if var entry = used[item.id] {
                entry.texts.append(text)
                if let converted, entry.comparable, let amount = entry.amount { entry.amount = amount + converted }
                else { entry.comparable = false; entry.amount = nil }
                used[item.id] = entry
            } else {
                order.append(item.id)
                used[item.id] = (item, converted, [text], converted != nil)
            }
        }

        return order.compactMap { id in
            guard let entry = used[id] else { return nil }
            let action: PantryChange.Action
            if entry.comparable, let amount = entry.amount {
                let left = entry.item.quantity - amount
                action = isEmpty(left, unit: entry.item.unit) ? .useUp : .reduce(to: PantryUnits.tidy(left, unit: entry.item.unit.rawValue))
            } else {
                action = .keep
            }
            return PantryChange(item: entry.item, usedText: entry.texts.joined(separator: " + "),
                                action: action, suggested: action, needsCheck: !entry.comparable)
        }
    }

    private static func usedText(_ ingredient: Ingredient) -> String {
        guard let quantity = ingredient.quantity else { return "some" }
        let number = quantity.formatted(.number.precision(.fractionLength(0...2)))
        switch PantryUnit(loose: ingredient.unit) {
        case .count: return number
        case .pack: return quantity == 1 ? "1 pack" : "\(number) packs"
        case .portion: return quantity == 1 ? "1 portion" : "\(number) portions"
        case let unit?: return "\(number) \(unit.rawValue)"
        case nil: return "\(number) \(PantryUnits.plural(ingredient.unit, quantity))"
        }
    }
}
