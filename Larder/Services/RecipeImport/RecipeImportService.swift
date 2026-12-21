import Foundation

/// Turns the page Tommy has open into a recipe to review (Tommy, 21/12). The page's own recipe block
/// first, which costs nothing; Claude (the light model) only reads the page text when there isn't one.
protocol RecipeImportService: Sendable {
    func recipe(from page: RecipeImport.Page) async throws(RecipeImportError) -> Recipe
}

enum RecipeImportError: Error, Equatable {
    case claude(ClaudeError)
    case notARecipe

    var message: String {
        switch self {
        case .notARecipe: "This page doesn't look like a single recipe. Open a recipe, then tap Add to Larder."
        case .claude(let error): error.message
        }
    }
}

struct ClaudeRecipeImportService: RecipeImportService {
    var client = ClaudeClient()

    func recipe(from page: RecipeImport.Page) async throws(RecipeImportError) -> Recipe {
        if let recipe = RecipeImport.recipe(fromJSONLD: page.jsonLD, url: page.url) { return recipe }
        guard let prompt = Prompts.text("recipe-import"), let schema = Prompts.data("recipe-import.schema", ext: "json") else {
            throw .claude(.badResponse)
        }
        let reply: String
        do {
            reply = try await client.jsonReply(.recipeImport, system: prompt, text: RecipeImport.textForClaude(page),
                                               schemaJSON: schema, effort: "low", maxTokens: 4_000)
        } catch {
            throw .claude(error)
        }
        let recipe: Recipe?
        do { recipe = try RecipeImport.parseClaude(reply, url: page.url) } catch { throw .claude(error) }
        guard let recipe else { throw .notARecipe }
        return recipe
    }
}

/// For previews and the simulator without a key.
struct FixtureRecipeImportService: RecipeImportService {
    func recipe(from page: RecipeImport.Page) async throws(RecipeImportError) -> Recipe {
        if let recipe = RecipeImport.recipe(fromJSONLD: page.jsonLD, url: page.url) { return recipe }
        throw .notARecipe
    }
}
