import Foundation
import Testing
@testable import Larder

struct IdeasParserTests {
    @Test func parsesAGoodReply() throws {
        let result = try IdeasParser.parse(FixtureMealIdeasService.reply, pantryIDs: [:], servings: 2)
        #expect(result.ideas.count == 3)
        #expect(result.skipped == 0)
        let pie = try #require(result.ideas.first)
        #expect(pie.title == "Chicken, leek & mushroom pie")
        #expect(pie.minutes == 45)
        #expect(pie.kcalPerServing == 650)
        #expect(pie.servings == 2)
        #expect(pie.ingredients.count == 7)
        #expect(pie.method.count == 4)
        let salt = try #require(pie.ingredients.last)
        #expect(salt.isStaple)
        #expect(salt.quantity == nil)
    }

    @Test func mapsKnownPantryIDsAndIgnoresMadeUpOnes() throws {
        let leeks = UUID()
        let reply = """
        {"ideas":[{"title":"Leek soup","minutes":30,"kcal_per_serving":300,"servings":2,
          "ingredients":[
            {"name":"Leeks","quantity":2,"unit":"count","pantry_id":"p1","staple":false},
            {"name":"Stock","quantity":500,"unit":"ml","pantry_id":"p99","staple":false}],
          "method":["Soften the leeks.","Add the stock and simmer."]}]}
        """
        let idea = try #require(IdeasParser.parse(reply, pantryIDs: ["p1": leeks], servings: 2).ideas.first)
        #expect(idea.ingredients[0].pantryID == leeks)
        #expect(idea.ingredients[1].pantryID == nil)
    }

    @Test func keepsGoodMealsAndCountsBadOnesInAPartialReply() throws {
        let reply = """
        {"ideas":[
          {"title":"Omelette","minutes":10,"kcal_per_serving":null,"servings":2,
           "ingredients":[{"name":"Eggs","quantity":4,"unit":"count","pantry_id":null,"staple":false},
                          {"name":"","quantity":1,"unit":"count","pantry_id":null,"staple":false},
                          {"quantity":1}],
           "method":["Beat the eggs.","", "Cook."]},
          {"title":"No ingredients","minutes":10,"kcal_per_serving":100,"servings":2,"ingredients":[],"method":["Wait."]},
          {"title":"No method","minutes":10,"kcal_per_serving":100,"servings":2,
           "ingredients":[{"name":"Rice","quantity":100,"unit":"g","pantry_id":null,"staple":false}],"method":[]},
          {"minutes":10},
          42
        ]}
        """
        let result = try IdeasParser.parse(reply, pantryIDs: [:], servings: 2)
        #expect(result.ideas.map(\.title) == ["Omelette"])
        #expect(result.skipped == 4)
        #expect(result.ideas[0].ingredients.map(\.name) == ["Eggs"])
        #expect(result.ideas[0].method == ["Beat the eggs.", "Cook."])
        #expect(result.ideas[0].kcalPerServing == nil)
    }

    @Test func outOfRangeNumbersBecomeNilOrDefaults() throws {
        let reply = """
        {"ideas":[{"title":"Toast","minutes":-5,"kcal_per_serving":99999,"servings":0,
          "ingredients":[{"name":"Bread","quantity":-2,"unit":"count","pantry_id":null,"staple":"yes"},
                         {"name":"Butter","quantity":true,"unit":"g","pantry_id":null,"staple":false}],
          "method":["Toast it."]}]}
        """
        let idea = try #require(IdeasParser.parse(reply, pantryIDs: [:], servings: 3).ideas.first)
        #expect(idea.minutes == nil)
        #expect(idea.kcalPerServing == nil)
        #expect(idea.servings == 3)
        #expect(idea.ingredients[0].quantity == nil)
        #expect(idea.ingredients[0].isStaple == false)
        #expect(idea.ingredients[1].quantity == nil)
    }

    @Test func toleratesACodeFence() throws {
        let fenced = "```json\n" + FixtureMealIdeasService.reply + "\n```"
        #expect(try IdeasParser.parse(fenced, pantryIDs: [:], servings: 2).ideas.count == 3)
    }

    @Test(arguments: ["", "Sorry, I can't help with that.", "[1,2,3]", "{\"ideas\": ", "null"])
    func garbageThrowsNotJSON(_ reply: String) {
        #expect(throws: IdeasParseError.notJSON) { try IdeasParser.parse(reply, pantryIDs: [:], servings: 2) }
    }

    @Test func wrongShapeThrowsMissingIdeas() {
        #expect(throws: IdeasParseError.missingIdeas) {
            try IdeasParser.parse(#"{"meals": []}"#, pantryIDs: [:], servings: 2)
        }
    }

    @Test func emptyIdeasIsValid() throws {
        let result = try IdeasParser.parse(#"{"ideas": []}"#, pantryIDs: [:], servings: 2)
        #expect(result.ideas.isEmpty)
        #expect(result.skipped == 0)
    }

    @Test func schemaAndPromptShipInTheApp() throws {
        let url = try #require(Bundle.main.url(forResource: "meal-ideas.schema", withExtension: "json"))
        let schema = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(schema["additionalProperties"] as? Bool == false)
        #expect(Prompts.text("meal-ideas")?.isEmpty == false)
    }

    @Test func pantryListGivesShortIDsInUseByOrder() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9))!
        let rice = PantryItem(name: "Rice", location: .cupboard, quantity: 1, unit: .kg)
        let chicken = PantryItem(name: "Chicken thighs", location: .fridge, quantity: 6,
                                 useBy: calendar.date(byAdding: .day, value: 1, to: now))
        let (text, ids) = IdeasPrompt.pantryList([rice, chicken], now: now, calendar: calendar)
        #expect(text == "[p1] Chicken thighs, 6, fridge, use within 1 day\n[p2] Rice, 1 kg, cupboard")
        #expect(ids == ["p1": chicken.id, "p2": rice.id])
    }

    @Test func userMessageIncludesFiltersAndAlreadySuggested() {
        let request = IdeasRequest(pantry: [], servings: 2, filters: [.quick, .nothingToBuy], alreadySuggested: ["Pie"])
        let message = IdeasPrompt.userMessage(request, pantryText: "")
        #expect(message.contains("(nothing)"))
        #expect(message.contains(IdeaFilter.quick.instruction))
        #expect(message.contains(IdeaFilter.nothingToBuy.instruction))
        #expect(!message.contains(IdeaFilter.useItUp.instruction))
        #expect(message.contains("- Pie"))
    }
}
