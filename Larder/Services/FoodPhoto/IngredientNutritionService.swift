import Foundation

/// Claude's estimate for one recipe ingredient, for leaving it out or adding it (Tommy, 10/12).
enum IngredientNutritionParser {
    /// The whole amount's nutrition. Rejects replies outside sensible bounds.
    static func parse(_ text: String) throws(PhotoEstimateError) -> Nutrition {
        guard let data = JSONText.stripCodeFence(text).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let kcal = number(object["kcal"]), kcal >= 0, kcal <= 10_000
        else { throw .unreadable }
        func macro(_ key: String) -> Double { min(max(number(object[key]) ?? 0, 0), 1_000) }
        return Nutrition(kcal: kcal, protein: macro("protein_g"), carbs: macro("carbs_g"), fat: macro("fat_g"))
    }

    static func message(recipe: Recipe, ingredient: Ingredient) -> String {
        "Recipe: \(recipe.title.prefix(100)), for \(recipe.servings) servings.\nIngredient: \(ingredient.displayText.prefix(120))"
    }

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue.isFinite ? number.doubleValue : nil
    }
}

protocol IngredientNutritionService: Sendable {
    func estimate(_ ingredient: Ingredient, in recipe: Recipe) async throws(PhotoEstimateError) -> Nutrition
}

extension IngredientNutritionService where Self == ClaudeIngredientNutritionService {
    /// Claude, or the canned reply for previews and the simulator.
    static var current: any IngredientNutritionService {
        ClaudeFixtures.enabled("-LarderPhotoFixture") ? FixtureIngredientNutritionService() : ClaudeIngredientNutritionService()
    }
}

struct ClaudeIngredientNutritionService: IngredientNutritionService {
    var client = ClaudeClient()

    func estimate(_ ingredient: Ingredient, in recipe: Recipe) async throws(PhotoEstimateError) -> Nutrition {
        if let known = ingredient.nutrition { return known }
        guard let prompt = Prompts.text("ingredient-nutrition"),
              let schema = Prompts.data("ingredient-nutrition.schema", ext: "json") else { throw .claude(.badResponse) }
        let reply: String
        do {
            reply = try await client.jsonReply(.foodLookup, system: prompt,
                                               text: IngredientNutritionParser.message(recipe: recipe, ingredient: ingredient),
                                               schemaJSON: schema, effort: "low", maxTokens: 2_000)
        } catch {
            throw .claude(error)
        }
        return try IngredientNutritionParser.parse(reply)
    }
}

struct FixtureIngredientNutritionService: IngredientNutritionService {
    var delay: Duration = .milliseconds(600)

    func estimate(_ ingredient: Ingredient, in recipe: Recipe) async throws(PhotoEstimateError) -> Nutrition {
        if let known = ingredient.nutrition { return known }
        try? await Task.sleep(for: delay)
        return try IngredientNutritionParser.parse(#"{"kcal":440,"protein_g":12,"carbs_g":72,"fat_g":10,"confidence":"medium"}"#)
    }
}
