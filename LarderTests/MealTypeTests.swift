import CoreData
import Foundation
import Testing
@testable import Larder

/// LARD-79: every recipe and idea knows which meals it suits.
@MainActor
@Suite struct MealTypeTests {
    @Test func titlesGiveSensibleMealTypes() {
        #expect(MealTypeRules.guess(title: "Fluffy pancakes with berries") == [.breakfast])
        #expect(MealTypeRules.guess(title: "Overnight oats") == [.breakfast])
        #expect(MealTypeRules.guess(title: "Spinach & cheddar frittata") == [.breakfast, .lunch, .dinner])
        #expect(MealTypeRules.guess(title: "Ham & cheese toastie") == [.lunch])
        #expect(MealTypeRules.guess(title: "Leek & potato soup") == [.lunch, .dinner])
        #expect(MealTypeRules.guess(title: "Classic sourdough bread") == [.snack])
        #expect(MealTypeRules.guess(title: "Chicken, leek & mushroom pie") == [.lunch, .dinner])
        // Savoury things that share a word with a snack stay mains.
        #expect(MealTypeRules.guess(title: "Salmon traybake") == [.lunch, .dinner])
        #expect(MealTypeRules.guess(title: "Thai fish cakes") == [.lunch, .dinner])
        #expect(MealTypeRules.guess(title: "Lamb flatbreads with yoghurt dip") == [.lunch, .dinner])
        #expect(MealTypeRules.guess(title: "Chocolate brownies") == [.snack])
        // The pitch helps only when the title says nothing.
        #expect(MealTypeRules.guess(title: "Sunday special", pitch: "Stacked pancakes for a slow morning.") == [.breakfast])
    }

    @Test func pancakesNeverFitADinnerSlot() {
        let pancakes = Recipe(title: "Pancakes", ingredients: [], method: [])
        #expect(pancakes.fits(.breakfast))
        #expect(!pancakes.fits(.dinner))
        #expect(!pancakes.fits(.lunch))
        // Claude's answer wins over the title rules.
        var savoury = pancakes
        savoury.mealTypes = [.dinner]
        #expect(savoury.fits(.dinner))
    }

    @Test func claudeMealTypesAreParsedAndUnknownOnesDropped() throws {
        let reply = """
        {"ideas":[{"title":"Porridge","pitch":"Warm oats.","minutes":10,"kcal_per_serving":300,
          "uses":[],"buy":[],"meal_types":["Breakfast","brunch","snack"]},
          {"title":"Fish pie","pitch":"Comfort.","minutes":50,"kcal_per_serving":600,"uses":[],"buy":[],"meal_types":["elevenses"]}]}
        """
        let ideas = try IdeasParser.parse(reply, pantryIDs: [:], servings: 2).ideas
        #expect(ideas[0].mealTypes == [.breakfast, .snack])
        // Nothing usable: left nil, so the title rules decide.
        #expect(ideas[1].mealTypes == nil)
        #expect(ideas[1].meals == [.lunch, .dinner])
    }

    @Test func theRequestSaysWhichMeal() {
        let message = IdeasPrompt.userMessage(IdeasRequest(pantry: [], meal: .breakfast), pantryText: "")
        #expect(message.contains("Meal: breakfast"))
        #expect(IdeasPrompt.userMessage(IdeasRequest(pantry: []), pantryText: "").contains("Meal: dinner"))
    }

    @Test func mealTypesAreStoredAndSharedWithThePlan() throws {
        let store = HouseholdStore(kind: .inMemory)
        var recipe = Recipe(title: "Shakshuka", ingredients: [Ingredient(name: "Eggs", quantity: 4)], method: ["Cook."])
        recipe.mealTypes = [.breakfast, .lunch]
        try store.addToPlan(recipe, on: Calendar.current.startOfDay(for: .now), slot: .breakfast)
        let planned = try #require(store.plan.first)
        #expect(planned.slot == .breakfast)
        #expect(planned.recipe?.mealTypes == [.breakfast, .lunch])
    }

    @Test func version2StoreMigratesAndBackFillsMealTypes() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "larder-mealtypes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(HouseholdSchema.makeModel(version: 2).entitiesByName["Recipe"]?.attributesByName["mealTypes"] == nil)
        try OldStores.make(version: 2, in: folder, titles: ["Buttermilk pancakes", "Chicken curry"])

        let store = HouseholdStore(kind: .directory(folder))
        #expect(store.loadError == nil)
        let recipes = store.plan.compactMap(\.recipe)
        #expect(recipes.count == 2)
        #expect(recipes.first { $0.title == "Buttermilk pancakes" }?.mealTypes == [.breakfast])
        #expect(recipes.first { $0.title == "Chicken curry" }?.mealTypes == [.lunch, .dinner])
        // Once only: a second pass finds nothing to fill.
        #expect(store.backfillMealTypes() == 0)

        let url = folder.appending(path: "Household-private.sqlite")
        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: url)
        #expect(HouseholdSchema.model.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata))
    }

    @Test func version1StoreGoesStraightToTheLatest() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "larder-v1-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try OldStores.make(version: 1, in: folder, titles: ["Porridge"])
        let store = HouseholdStore(kind: .directory(folder))
        #expect(store.plan.first?.recipe?.mealTypes == [.breakfast])
        #expect(store.plan.first?.recipe?.rating == nil)
    }

    @Test func savedIdeasGetMealTypesWhenLoaded() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "ideas-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let old = IdeasCache(file: file)
        old.save([Recipe(title: "Pancakes", ingredients: [], method: [])], pantry: "p", filters: [], servings: 2)
        let reopened = IdeasCache(file: file)
        #expect(reopened.entries.first?.ideas.first?.mealTypes == [.breakfast])
    }
}
