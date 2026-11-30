import Foundation

struct IdeasParseResult: Equatable, Sendable {
    var ideas: [Recipe]
    /// Meals in the reply that couldn't be used (no title, no ingredients, no method).
    var skipped: Int
}

enum IdeasParseError: Error, Equatable {
    case notJSON
    case missingIdeas
}

/// Validates Claude's meal ideas. Structured outputs should give the right shape,
/// but every field is still checked: a bad meal is skipped and counted, a bad
/// ingredient is dropped, an unknown pantry id is ignored, and a reply that isn't
/// `{"ideas": [...]}` throws so the screen can show an error.
enum IdeasParser {
    static let maxIdeas = 6
    static let maxIngredients = 30
    static let maxSteps = 15
    static let maxTitleLength = 80
    static let maxStepLength = 400

    static func parse(_ text: String, pantryIDs: [String: UUID], servings: Int) throws(IdeasParseError) -> IdeasParseResult {
        guard let data = JSONText.stripCodeFence(text).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { throw .notJSON }
        guard let entries = object["ideas"] as? [Any] else { throw .missingIdeas }

        var ideas: [Recipe] = []
        var skipped = 0
        for entry in entries {
            if ideas.count < maxIdeas, let recipe = recipe(from: entry, pantryIDs: pantryIDs, servings: servings) {
                ideas.append(recipe)
            } else {
                skipped += 1
            }
        }
        return IdeasParseResult(ideas: ideas, skipped: skipped)
    }

    private static func recipe(from entry: Any, pantryIDs: [String: UUID], servings requested: Int) -> Recipe? {
        guard let fields = entry as? [String: Any],
              let title = cleaned(fields["title"], max: maxTitleLength)
        else { return nil }

        let ingredients = ((fields["ingredients"] as? [Any]) ?? [])
            .prefix(maxIngredients)
            .compactMap { ingredient(from: $0, pantryIDs: pantryIDs) }
        let method = ((fields["method"] as? [Any]) ?? [])
            .prefix(maxSteps)
            .compactMap { cleaned($0, max: maxStepLength) }
        guard !ingredients.isEmpty, !method.isEmpty else { return nil }

        return Recipe(title: title,
                      minutes: integer(fields["minutes"], in: 1...600),
                      kcalPerServing: integer(fields["kcal_per_serving"], in: 50...3000),
                      servings: integer(fields["servings"], in: 1...12) ?? requested,
                      ingredients: ingredients,
                      method: method)
    }

    private static func ingredient(from entry: Any, pantryIDs: [String: UUID]) -> Ingredient? {
        guard let fields = entry as? [String: Any],
              let name = cleaned(fields["name"], max: maxTitleLength)
        else { return nil }
        var quantity: Double?
        if let number = number(fields["quantity"]), number.isFinite, number > 0, number < 100_000 { quantity = number }
        let unit = cleaned(fields["unit"], max: 20) ?? "count"
        let pantryID = (fields["pantry_id"] as? String).flatMap { pantryIDs[$0.trimmingCharacters(in: .whitespaces)] }
        let isStaple = (fields["staple"] as? Bool) ?? false
        return Ingredient(name: name, quantity: quantity, unit: unit, pantryID: pantryID, isStaple: isStaple && pantryID == nil)
    }

    private static func cleaned(_ value: Any?, max: Int) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return String(text.prefix(max))
    }

    /// NSNumber covers ints and doubles; JSON booleans are excluded.
    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    private static func integer(_ value: Any?, in range: ClosedRange<Int>) -> Int? {
        guard let number = number(value), number.isFinite else { return nil }
        let rounded = Int(number.rounded())
        return range.contains(rounded) ? rounded : nil
    }
}

enum JSONText {
    /// Structured outputs shouldn't wrap JSON in ``` fences, but tolerate it.
    static func stripCodeFence(_ text: String) -> String {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") else { return trimmed }
        if let firstNewline = trimmed.firstIndex(of: "\n") { trimmed = String(trimmed[firstNewline...]) }
        if trimmed.hasSuffix("```") { trimmed.removeLast(3) }
        return trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
