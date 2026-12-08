import Foundation

/// What logging food that wasn't planned takes out of the larder: a snack, a yoghurt, a bar
/// scanned from the cupboard (Tommy, 08/12). Pure, so it's tested.
///
/// Photo estimates are left out: they're plated meals, not a thing from the cupboard. Usuals saved
/// from a cooked recipe are left out too, as cooking it already took the ingredients.
enum LoggedFoodLarder {
    struct Item: Equatable, Sendable {
        var name: String
        var quantity: Double
        /// "g", "ml" or "portion".
        var unit: String
        var barcode: String?
    }

    static func changes(for items: [Item], pantry: [PantryItem]) -> [PantryChange] {
        let pantry = pantry.filter { !$0.isStaple }
        let ingredients = items.compactMap { item -> Ingredient? in
            guard let match = match(item, in: pantry) else { return nil }
            // A portion of something counted (a banana, a pot of yoghurt) is one of them.
            let unit = item.unit == "portion" && match.unit == .count ? "count" : item.unit
            return Ingredient(name: match.name, quantity: item.quantity, unit: unit, pantryID: match.id)
        }
        return PantryDeduction.changes(for: ingredients, pantry: pantry)
    }

    /// The same barcode wins; otherwise the name, as recipes match.
    static func match(_ item: Item, in pantry: [PantryItem]) -> PantryItem? {
        if let code = item.barcode, !code.isEmpty,
           let found = PantrySorting.sorted(pantry.filter { $0.barcode == code }).first { return found }
        return RecipeMatching.candidates(Ingredient(name: item.name, quantity: item.quantity, unit: item.unit), in: pantry).first
    }

    static func item(_ draft: LogDraft) -> Item? {
        switch draft.candidate.source {
        case .photo, .plan: return nil
        case .claude, .barcode, .search: break
        }
        let unit: String
        switch draft.candidate.amount {
        case .portion: unit = "portion"
        case .per100(let text): unit = text
        }
        return Item(name: draft.name, quantity: draft.quantity, unit: unit, barcode: draft.candidate.barcode)
    }

    /// A usual's parts, read from their amounts ("40 g", "1 portion", "1½ portions").
    static func items(_ usual: Usual) -> [Item] {
        guard usual.recipeID == nil else { return [] }
        let parts = usual.kind == .combo && !usual.parts.isEmpty ? usual.parts : [usual.asPart]
        return parts.compactMap { part in
            guard part.confidence == nil, let (quantity, unit) = amount(part.amount ?? "1 portion") else { return nil }
            return Item(name: part.name, quantity: quantity, unit: unit)
        }
    }

    static func amount(_ text: String) -> (Double, String)? {
        let fractions: [Character: Double] = ["½": 0.5, "¼": 0.25, "¾": 0.75]
        let words = text.lowercased().split(separator: " ")
        guard let first = words.first else { return nil }
        var number = 0.0
        var digits = ""
        for character in first {
            if let fraction = fractions[character] { number += fraction } else { digits.append(character) }
        }
        if !digits.isEmpty {
            guard let value = Double(digits.replacingOccurrences(of: ",", with: ".")) else { return nil }
            number += value
        }
        guard number > 0 else { return nil }
        let unit = words.dropFirst().first.map(String.init) ?? "portion"
        switch unit {
        case "g", "ml": return (number, unit)
        case "portion", "portions": return (number, "portion")
        default: return nil
        }
    }
}
