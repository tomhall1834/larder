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
    static let maxIdeas = 7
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

    static let maxPitchLength = 160

    /// Which meals it suits (LARD-79). Nil if Claude gave none it knows, so the title rules decide.
    static func mealTypes(_ value: Any?) -> [MealType]? {
        let types = MealType.parse((value as? [Any] ?? []).compactMap { $0 as? String })
        return types.isEmpty ? nil : types
    }

    /// Asked-for recipes (LARD-78) say how hard they are. Anything else is dropped.
    static func difficulty(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
        switch text {
        case "easy": return "Easy"
        case "medium": return "Medium"
        case "harder", "hard": return "Harder"
        default: return nil
        }
    }
    static let maxToBuy = 6

    private static func recipe(from entry: Any, pantryIDs: [String: UUID], servings requested: Int) -> Recipe? {
        guard let fields = entry as? [String: Any],
              let title = cleaned(fields["title"], max: maxTitleLength)
        else { return nil }
        let minutes = integer(fields["minutes"], in: 1...600)
        let kcal = integer(fields["kcal_per_serving"], in: 50...3000)

        // A short idea (LARD-72): no ingredients or method yet.
        guard fields["ingredients"] != nil || fields["method"] != nil else {
            var seen = Set<UUID>()
            let uses = ((fields["uses"] as? [Any]) ?? [])
                .compactMap { ($0 as? String).flatMap { pantryIDs[$0.trimmingCharacters(in: .whitespaces)] } }
                .filter { seen.insert($0).inserted }
            let buy = ((fields["buy"] as? [Any]) ?? []).prefix(maxToBuy).compactMap { cleaned($0, max: 40) }
            return Recipe(title: title, minutes: minutes, kcalPerServing: kcal, servings: requested,
                          ingredients: [], method: [],
                          pitch: cleaned(fields["pitch"], max: maxPitchLength), usesPantryIDs: uses, toBuy: buy,
                          difficulty: difficulty(fields["difficulty"]),
                          mealTypes: mealTypes(fields["meal_types"]))
        }

        guard let full = details(from: fields, pantryIDs: pantryIDs) else { return nil }
        return Recipe(title: title, minutes: minutes, kcalPerServing: kcal,
                      servings: integer(fields["servings"], in: 1...12) ?? requested,
                      ingredients: full.ingredients, method: full.method,
                      mealTypes: mealTypes(fields["meal_types"]),
                      proteinG: grams(fields["protein_g"]), carbsG: grams(fields["carbs_g"]), fatG: grams(fields["fat_g"]))
    }

    /// Ingredients and method, both needed.
    static func details(from fields: [String: Any], pantryIDs: [String: UUID]) -> (ingredients: [Ingredient], method: [String])? {
        let ingredients = ((fields["ingredients"] as? [Any]) ?? [])
            .prefix(maxIngredients)
            .compactMap { ingredient(from: $0, pantryIDs: pantryIDs) }
        let method = ((fields["method"] as? [Any]) ?? [])
            .prefix(maxSteps)
            .compactMap { cleaned($0, max: maxStepLength) }
        guard !ingredients.isEmpty, !method.isEmpty else { return nil }
        return (ingredients, method)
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

    static func cleaned(_ value: Any?, max: Int) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return String(text.prefix(max))
    }

    /// NSNumber covers ints and doubles; JSON booleans are excluded.
    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    /// A serving's grams of protein, carbs or fat: 0 to 300, to one decimal place.
    static func grams(_ value: Any?) -> Double? {
        guard let number = number(value), number.isFinite, (0...300).contains(number) else { return nil }
        return (number * 10).rounded() / 10
    }

    static func integer(_ value: Any?, in range: ClosedRange<Int>) -> Int? {
        guard let number = number(value), number.isFinite else { return nil }
        let rounded = Int(number.rounded())
        return range.contains(rounded) ? rounded : nil
    }
}

/// The full recipe for a short idea (LARD-72): `{"minutes", "kcal_per_serving", "servings",
/// "ingredients", "method"}`. Keeps the idea's id, title and pitch, so it replaces it in place.
enum RecipeDetailParser {
    static func parse(_ text: String, outline: Recipe, pantryIDs: [String: UUID],
                      servings: Int) throws(IdeasParseError) -> Recipe {
        guard let data = JSONText.stripCodeFence(text).data(using: .utf8),
              let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { throw .notJSON }
        guard let full = IdeasParser.details(from: fields, pantryIDs: pantryIDs) else { throw .missingIdeas }
        var recipe = outline
        recipe.ingredients = full.ingredients
        recipe.method = full.method
        recipe.servings = IdeasParser.integer(fields["servings"], in: 1...12) ?? servings
        recipe.minutes = IdeasParser.integer(fields["minutes"], in: 1...600) ?? outline.minutes
        recipe.kcalPerServing = IdeasParser.integer(fields["kcal_per_serving"], in: 50...3000) ?? outline.kcalPerServing
        // Grams a serving (LARD-87). Anything out of range is dropped rather than guessed.
        recipe.proteinG = IdeasParser.grams(fields["protein_g"]) ?? outline.proteinG
        recipe.carbsG = IdeasParser.grams(fields["carbs_g"]) ?? outline.carbsG
        recipe.fatG = IdeasParser.grams(fields["fat_g"]) ?? outline.fatG
        return recipe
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
