import Foundation

/// "Use 1" on a pantry row (LARD-71): how much one tap takes off, and what's left. Pure, so it's tested.
enum PantryUse {
    /// One typical use: one egg, tin or portion; 100 g or 100 ml of loose food.
    static func step(for unit: PantryUnit) -> Double {
        switch unit {
        case .count, .pack, .portion: 1
        case .g, .ml: 100
        case .kg, .l: 0.1
        }
    }

    /// The button's text: "−1", "−100 g", "−0.1 kg".
    static func buttonTitle(for unit: PantryUnit) -> String {
        let step = step(for: unit)
        let number = step.formatted(.number.precision(.fractionLength(0...2)))
        switch unit {
        case .count, .pack, .portion: return "−\(number)"
        case .g, .kg, .ml, .l: return "−\(number) \(unit.rawValue)"
        }
    }

    /// Amounts offered on a long press: a few steps, then "all of it".
    static func choices(for item: PantryItem) -> [Double] {
        let step = step(for: item.unit)
        let multiples: [Double] = item.unit == .g || item.unit == .ml ? [0.5, 1, 2, 2.5] : [1, 2, 3]
        return multiples.map { $0 * step }.filter { $0 < item.quantity }
    }

    enum Outcome: Equatable {
        /// Some is left.
        case updated(PantryItem)
        /// Nothing would be left: ask before removing the item.
        case usedUp
    }

    static func use(_ amount: Double, of item: PantryItem) -> Outcome {
        let left = item.quantity - amount
        guard left > 0.000_1 else { return .usedUp }
        var copy = item
        copy.quantity = PantryUnits.tidy(left, unit: item.unit.rawValue)
        return .updated(copy)
    }

    /// Words for an amount, e.g. "2", "250 g", "1 pack".
    static func amountText(_ amount: Double, unit: PantryUnit) -> String {
        var probe = PantryItem(name: "", location: .fridge)
        probe.quantity = amount
        probe.unit = unit
        return probe.quantityText
    }
}
