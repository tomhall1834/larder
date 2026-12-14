import Foundation

enum StorageLocation: String, Codable, CaseIterable, Identifiable, Sendable {
    case fridge, freezer, cupboard

    var id: Self { self }

    var title: String {
        switch self {
        case .fridge: "Fridge"
        case .freezer: "Freezer"
        case .cupboard: "Cupboard"
        }
    }
}

enum PantryUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case count, g, kg, ml, l, pack, portion

    var id: Self { self }

    /// Label for pickers.
    var title: String {
        switch self {
        case .count: "items"
        case .g: "g"
        case .kg: "kg"
        case .ml: "ml"
        case .l: "litres"
        case .pack: "packs"
        case .portion: "portions"
        }
    }

    /// Parses loose unit text from Claude or Open Food Facts ("grams", "L", "cl" is not handled).
    init?(loose text: String) {
        switch text.trimmingCharacters(in: .whitespaces).lowercased() {
        case "", "count", "item", "items", "x", "pcs", "piece", "pieces", "each": self = .count
        case "g", "gram", "grams", "gr": self = .g
        case "kg", "kilogram", "kilograms", "kilo", "kilos": self = .kg
        case "ml", "millilitre", "millilitres", "milliliter", "milliliters": self = .ml
        case "l", "litre", "litres", "liter", "liters": self = .l
        case "pack", "packs", "packet", "packets", "bag", "bags", "box", "boxes", "tin", "tins", "can", "cans", "jar", "jars", "bottle", "bottles": self = .pack
        case "portion", "portions", "serving", "servings": self = .portion
        default: return nil
        }
    }
}

enum PantrySource: String, Codable, CaseIterable, Sendable {
    /// `shopping`: ticked off the shopping list.
    /// `batch`: made in Prep & bake. Older app versions read it as manual.
    case scan, barcode, manual, shopping, batch
}

/// Where a staple stands (LARD-140). Staples are never deducted when you cook.
enum StapleStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case have, low, out

    var id: Self { self }

    var title: String {
        switch self {
        case .have: "Have"
        case .low: "Low"
        case .out: "Out"
        }
    }
}

/// A pantry item as the app sees it: a plain value, safe to pass between actors.
/// Stored as a `PantryItemEntity` in the household Core Data store (see docs/decisions.md).
struct PantryItem: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var name: String
    var location: StorageLocation
    var quantity: Double = 1
    var unit: PantryUnit = .count
    var useBy: Date?
    var source: PantrySource = .manual
    var addedAt: Date = .now
    var barcode: String?
    /// Set for spice-rack staples (LARD-140): tracked by status, never by quantity.
    var staple: StapleStatus?

    var isStaple: Bool { staple != nil }

    /// Leftovers or a batch portion: a meal already cooked. Its ingredients were used when it was
    /// cooked, so it's eaten as a meal and never counts as an ingredient for a recipe (Tommy, 14/12).
    var isCookedMeal: Bool { source == .batch || unit == .portion }

    /// "6", "900 g", "2 packs", "1.5 l".
    var quantityText: String {
        let number = quantity.formatted(.number.precision(.fractionLength(0...2)))
        switch unit {
        case .count: return number
        case .g, .kg, .ml, .l: return "\(number) \(unit.rawValue)"
        case .pack: return quantity == 1 ? "1 pack" : "\(number) packs"
        case .portion: return quantity == 1 ? "1 portion" : "\(number) portions"
        }
    }
}

extension PantryItem {
    /// A spice rack for previews and the simulator fixtures (LARD-140).
    static let stapleSamples: [PantryItem] = [
        PantryItem(name: "Salt", location: .cupboard, staple: .have),
        PantryItem(name: "Black pepper", location: .cupboard, staple: .have),
        PantryItem(name: "Olive oil", location: .cupboard, staple: .low),
        PantryItem(name: "Ground cumin", location: .cupboard, staple: .out),
        PantryItem(name: "Dried oregano", location: .cupboard, staple: .have),
    ]

    static let samples: [PantryItem] = {
        let day: TimeInterval = 86_400
        let now = Date.now
        return [
            PantryItem(name: "Chicken thighs", location: .fridge, quantity: 6, useBy: now + day, source: .scan),
            PantryItem(name: "Leeks", location: .fridge, quantity: 2, useBy: now + 2 * day, source: .scan),
            PantryItem(name: "Double cream", location: .fridge, quantity: 300, unit: .ml, useBy: now + 3 * day, source: .barcode),
            PantryItem(name: "Cheddar", location: .fridge, quantity: 200, unit: .g, useBy: now + 14 * day, source: .scan),
            PantryItem(name: "Beef chilli (homemade)", location: .freezer, quantity: 2, unit: .portion, addedAt: now - 18 * day),
            PantryItem(name: "Frozen peas", location: .freezer, quantity: 1, unit: .pack),
            PantryItem(name: "Salmon fillets", location: .freezer, quantity: 2),
            PantryItem(name: "Chopped tomatoes", location: .cupboard, quantity: 3, unit: .pack, source: .barcode),
            PantryItem(name: "Basmati rice", location: .cupboard, quantity: 1, unit: .kg),
        ]
    }()
}
