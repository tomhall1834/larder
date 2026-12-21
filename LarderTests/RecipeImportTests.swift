import Foundation
import Testing
@testable import Larder

/// Importing one recipe from a Good Food page (Tommy, 21/12).
struct RecipeImportTests {
    let url = URL(string: "https://www.bbcgoodfood.com/recipes/easy-chicken-curry")!

    @Test func onlyGoodFoodRecipePagesCanBeRead() {
        #expect(RecipeImport.canImport(url))
        #expect(!RecipeImport.canImport(URL(string: "https://www.bbcgoodfood.com/recipes/")!))
        #expect(!RecipeImport.canImport(URL(string: "https://www.bbcgoodfood.com/")!))
        #expect(!RecipeImport.canImport(URL(string: "https://account.bbc.com/signin")!))
        #expect(!RecipeImport.canImport(URL(string: "http://www.bbcgoodfood.com/recipes/easy-chicken-curry")!))
        #expect(!RecipeImport.canImport(URL(string: "https://bbcgoodfood.com.evil.example/recipes/x")!))
        #expect(!RecipeImport.canImport(nil))
    }

    @Test func readsTheRecipeBlockInAGraph() throws {
        let block = """
        {"@context":"https://schema.org","@graph":[{"@type":"WebPage","name":"Page"},
         {"@type":["Recipe"],"name":"Easy chicken curry","recipeYield":"Serves 4","totalTime":"PT1H5M",
          "recipeCategory":"Dinner, Main course",
          "nutrition":{"@type":"NutritionInformation","calories":"450 calories","proteinContent":"32g","carbohydrateContent":"20 g","fatContent":"25g"},
          "recipeIngredient":["1 tbsp vegetable oil","500g chicken thighs, cut into chunks","1 large onion, finely chopped",
            "400g can chopped tomatoes","2 x 400g tins chickpeas","½ tsp chilli flakes","1½ tbsp curry paste (mild)","salt and pepper"],
          "recipeInstructions":[{"@type":"HowToStep","text":"Heat the oil."}]}]}
        """
        let recipe = try #require(RecipeImport.recipe(fromJSONLD: ["{\"@type\":\"Organization\"}", block], url: url))
        #expect(recipe.title == "Easy chicken curry")
        #expect(recipe.servings == 4)
        #expect(recipe.minutes == 65)
        #expect(recipe.kcalPerServing == 450)
        #expect(recipe.proteinG == 32)
        #expect(recipe.carbsG == 20)
        #expect(recipe.mealTypes == [.dinner])
        // The method isn't copied: one step links back to the page.
        #expect(recipe.method == ["Follow the method on BBC Good Food: \(url.absoluteString)"])
        #expect(RecipeImport.sourceURL(recipe) == url)
        #expect(RecipeImport.sourceName(recipe) == "BBC Good Food")
        let lines = recipe.ingredients.map { "\($0.name)|\($0.quantity.map { "\($0)" } ?? "-")|\($0.unit)|\($0.isStaple)" }
        #expect(lines == [
            "Vegetable oil|1.0|tbsp|true",
            "Chicken thighs|500.0|g|false",
            "Large onion|1.0|count|false",
            "Chopped tomatoes|1.0|tin|false",
            "Chickpeas|2.0|tin|false",
            "Chilli flakes|0.5|tsp|false",
            "Curry paste|1.5|tbsp|false",
            "Salt and pepper|-|count|true",
        ])
    }

    @Test func noRecipeBlockMeansClaudeReadsThePage() {
        #expect(RecipeImport.recipe(fromJSONLD: ["{\"@type\":\"WebPage\"}", "not json"], url: url) == nil)
        #expect(RecipeImport.recipe(fromJSONLD: ["{\"@type\":\"Recipe\",\"name\":\"Empty\"}"], url: url) == nil)
    }

    @Test func amountsAndTimes() {
        #expect(RecipeImport.minutes(fromISO: "PT45M") == 45)
        #expect(RecipeImport.minutes(fromISO: "P0DT1H0M") == 60)
        #expect(RecipeImport.minutes(fromISO: "PT0S") == nil)
        #expect(RecipeImport.servings(["4", "4 servings"]) == 4)
        #expect(RecipeImport.servings("Makes 12") == 12)
        #expect(RecipeImport.servings("Serves 200") == nil)
        #expect(RecipeImport.ingredient(fromLine: "1/2 lemon, juiced")?.quantity == 0.5)
        #expect(RecipeImport.ingredient(fromLine: "2-3 garlic cloves")?.quantity == 2)
        #expect(RecipeImport.ingredient(fromLine: "3 garlic cloves, crushed")?.name == "Garlic cloves")
        #expect(RecipeImport.ingredient(fromLine: "1kg potatoes")?.unit == "kg")
        #expect(RecipeImport.ingredient(fromLine: "a handful of basil")?.name == "Handful of basil")
        #expect(RecipeImport.ingredient(fromLine: "   ") == nil)
    }

    @Test func claudesReplyIsChecked() throws {
        let reply = """
        {"is_recipe":true,"title":"Veggie chilli","servings":4,"minutes":40,"kcal_per_serving":380,
         "ingredients":[{"name":"Kidney beans","quantity":2,"unit":"tins","is_staple":false},
                        {"name":"","quantity":1,"unit":"g","is_staple":false},
                        {"name":"Olive oil","quantity":1,"unit":"tbsp","is_staple":true}]}
        """
        let recipe = try #require(try RecipeImport.parseClaude(reply, url: url))
        #expect(recipe.title == "Veggie chilli")
        #expect(recipe.ingredients.count == 2)
        #expect(recipe.ingredients[0].unit == "tin")
        #expect(recipe.ingredients[1].isStaple)
        #expect(RecipeImport.sourceURL(recipe) == url)
        #expect(try RecipeImport.parseClaude("{\"is_recipe\":false,\"title\":\"\",\"servings\":null,\"minutes\":null,\"kcal_per_serving\":null,\"ingredients\":[]}", url: url) == nil)
        #expect(throws: ClaudeError.unreadableReply) { try RecipeImport.parseClaude("nope", url: url) }
    }

    @Test func claudesRecipesHaveNoSourceLink() {
        let recipe = Recipe(title: "Stew", ingredients: [], method: ["Brown the meat.", "Simmer."])
        #expect(RecipeImport.sourceURL(recipe) == nil)
    }
}
