import CoreData
import Foundation
import Testing
@testable import Larder

/// Prep and bake (Tommy, 07/12): batches planned, bought for, made into the larder, and eaten.
@MainActor
@Suite struct BatchTests {
    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: .now) }

    private var soup: Recipe {
        Recipe(title: "Leek & potato soup", minutes: 50, kcalPerServing: 240, servings: 6,
               ingredients: [Ingredient(name: "Leeks", quantity: 3, unit: "count"),
                             Ingredient(name: "Potatoes", quantity: 600, unit: "g")],
               method: ["Cook it."], mealTypes: [.lunch])
    }

    @Test func modelVersion6AddsBatchesAndMigrates() throws {
        let v5 = HouseholdSchema.makeModel(version: 5)
        let v6 = HouseholdSchema.makeModel(version: 6)
        #expect(v5.entitiesByName["Batch"] == nil)
        let batch = try #require(v6.entitiesByName["Batch"])
        for attribute in batch.attributesByName.values { #expect(attribute.isOptional) }
        for relationship in batch.relationshipsByName.values { #expect(relationship.isOptional && relationship.inverseRelationship != nil) }
        #expect(throws: Never.self) { try NSMappingModel.inferredMappingModel(forSourceModel: v5, destinationModel: v6) }

        let folder = FileManager.default.temporaryDirectory.appending(path: "batch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try OldStores.make(version: 5, in: folder, titles: ["Chicken curry"])
        let store = HouseholdStore(kind: .directory(folder))
        #expect(store.loadError == nil)
        #expect(store.plan.count == 1)
        try store.addBatch(soup, on: today, location: .freezer)
        #expect(store.batches.map(\.title) == ["Leek & potato soup"])
    }

    @Test func aPlannedBatchPutsItsIngredientsOnTheShoppingList() throws {
        let store = HouseholdStore.preview([PantryItem(name: "Leeks", location: .fridge, quantity: 3)])
        try store.addBatch(soup, on: today, location: .freezer)
        try store.updateShoppingFromPlan()
        #expect(store.shopping.map(\.name) == ["Potatoes"])
        // Made, it needs nothing more.
        let batch = try #require(store.batches.first)
        try store.madeBatch(batch.id, changes: [], item: Batches.pantryItem(for: batch, portions: 6, location: .freezer, useBy: nil))
        try store.updateShoppingFromPlan()
        #expect(store.shopping.isEmpty)
    }

    @Test func madeItUsesTheIngredientsAndFillsTheLarderAndCanBeUndone() throws {
        let leeks = PantryItem(name: "Leeks", location: .fridge, quantity: 4)
        let store = HouseholdStore.preview([leeks])
        try store.addBatch(soup, on: today, location: .freezer)
        let batch = try #require(store.batches.first)
        let changes = PantryDeduction.changes(for: soup.ingredients, pantry: store.pantry)
        let item = Batches.pantryItem(for: batch, portions: 5, location: .freezer,
                                      useBy: Batches.suggestedUseBy(.freezer, madeOn: today))
        try store.madeBatch(batch.id, changes: changes, item: item)
        #expect(store.batches.first?.isMade == true)
        #expect(store.pantry.first { $0.name == "Leeks" }?.quantity == 1)
        let made = try #require(store.pantry.first { $0.source == .batch })
        #expect(made.name == "Leek & potato soup" && made.quantity == 5 && made.unit == .portion && made.location == .freezer)
        #expect(Batches.inLarder(store.pantry, batches: store.batches).first?.batch?.id == batch.id)

        try store.unmakeBatch(batch.id, item: item.id, restoring: changes.map(\.item))
        #expect(store.batches.first?.isMade == false)
        #expect(store.pantry.map(\.name) == ["Leeks"])
        #expect(store.pantry.first?.quantity == 4)
    }

    @Test func aMealFromTheFreezerTakesItsPortionsOut() throws {
        let frozen = PantryItem(name: "Leek & potato soup", location: .freezer, quantity: 6, unit: .portion, source: .batch)
        let batch = Batch(day: today, recipe: soup, location: .freezer, madeAt: today)
        let meal = Batches.mealRecipe(from: frozen, batch: batch, servings: 2)
        #expect(meal.title == "From the freezer: Leek & potato soup")
        #expect(meal.kcalPerServing == 240)
        #expect(meal.method.first?.contains("Defrost") == true)
        // Nothing to buy, and Cooked it takes 2 portions.
        #expect(RecipeMatching.needLine(meal.ingredients, in: []) == "Nothing to buy")
        let changes = PantryDeduction.changes(for: meal.ingredients, pantry: [frozen])
        #expect(changes.first?.action == .reduce(to: 4))
    }

    @Test func removingABatchKeepsWhatWasMade() throws {
        let store = HouseholdStore.preview([])
        try store.addBatch(soup, on: today, location: .freezer)
        let batch = try #require(store.batches.first)
        try store.madeBatch(batch.id, changes: [], item: Batches.pantryItem(for: batch, portions: 6, location: .freezer, useBy: nil))
        try store.removeBatch(batch.id)
        #expect(store.batches.isEmpty)
        #expect(store.pantry.map(\.name) == ["Leek & potato soup"])
    }

    @Test func suggestionsAndWording() {
        #expect(Batches.suggestedLocation(for: "Sourdough loaf") == .cupboard)
        #expect(Batches.suggestedLocation(for: "Beef chilli") == .freezer)
        #expect(Batches.suggestedUseBy(.fridge, madeOn: today) == calendar.date(byAdding: .day, value: 2, to: today))
        #expect(Batches.suggestedUseBy(.freezer, madeOn: today) == calendar.date(byAdding: .month, value: 3, to: today))
        let batch = Batch(day: today, recipe: soup, location: .freezer)
        #expect(Batches.line(batch) == "Today · Makes 6 portions · Freezer")
        let old = Batch(day: calendar.date(byAdding: .day, value: -3, to: today)!, recipe: soup)
        let made = Batch(day: today, recipe: soup, madeAt: today)
        #expect(Batches.upcoming([old, made, batch]).map(\.id) == [batch.id])
    }
}

/// Asking Claude about a food search couldn't find (Tommy, 07/12: sourdough).
@Suite struct FoodLookupParserTests {
    @Test func repliesBecomeEstimatesStartingAtTheirPortion() throws {
        let foods = try FoodLookupParser.parse(FixtureFoodLookupService.reply)
        #expect(foods.map(\.name) == ["Sourdough bread", "Sourdough bread, wholemeal"])
        let bread = try #require(foods.first)
        #expect(bread.source == .claude(.high))
        #expect(bread.amount == .per100(unit: "g"))
        #expect(bread.defaultQuantity == 50)
        #expect(bread.nutrition(quantity: bread.defaultQuantity).roundedKcal == 125)
        #expect(bread.detail == "1 slice ≈ 50 g · Claude estimate")
        var draft = LogDraft(bread)
        #expect(draft.confidence == .high)
        draft.setQuantity(100)
        #expect(draft.entry(meal: .breakfast).source == "Claude estimate")
    }

    @Test func badEntriesAreDroppedAndNotFoodIsEmpty() throws {
        let reply = #"{"foods":[{"name":"","kcal_per_100":200},{"name":"Rocks","kcal_per_100":5000,"confidence":"high"},{"name":"Thing","kcal_per_100":120,"confidence":"sure"}]}"#
        let foods = try FoodLookupParser.parse(reply)
        #expect(foods.map(\.name) == ["Thing"])
        #expect(foods.first?.source == .claude(.low))
        #expect(try FoodLookupParser.parse(#"{"foods":[]}"#).isEmpty)
        #expect(throws: PhotoEstimateError.unreadable) { try FoodLookupParser.parse("nope") }
    }

    @Test func mealPrepsOfferMadeAndUnmadeBatchesWithSparePortions() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let day = { (n: Int) in calendar.date(byAdding: .day, value: n, to: today)! }
        let chilli = Recipe(title: "Chilli", minutes: 60, servings: 6, ingredients: [], method: [])
        let soup = Recipe(title: "Soup", minutes: 40, servings: 4, ingredients: [], method: [])
        let toMake = Batch(day: day(1), recipe: chilli, location: .fridge)
        let later = Batch(day: day(4), recipe: soup, location: .freezer)
        let madeBatch = Batch(day: day(-3), recipe: Recipe(title: "Stew", minutes: 90, servings: 4, ingredients: [], method: []),
                              location: .freezer, madeAt: day(-3))
        let stew = PantryItem(name: "Stew", location: .freezer, quantity: 3, unit: .portion, source: .batch)
        // Two portions of chilli already on Tuesday's dinner, and one of stew on a lunch.
        let chilliDinner = PlanEntry(day: day(1), slot: .dinner,
                                     recipe: Leftovers.recipe(of: chilli, servings: 2, prep: true, daysLater: 0, cookedOn: day(1), batch: .fridge))
        let stewLunch = PlanEntry(day: day(2), slot: .lunch, recipe: Batches.mealRecipe(from: stew, batch: madeBatch, servings: 1))
        let options = Batches.options(for: day(2), batches: [toMake, later, madeBatch], pantry: [stew],
                                      plan: [chilliDinner, stewLunch])
        #expect(options.map(\.title) == ["Stew", "Chilli", "Soup"])
        #expect(options[0].spare == 2 && options[0].canUse)
        #expect(options[1].spare == 4 && options[1].canUse)
        // Made after the meal, so not yet.
        #expect(!options[2].canUse)
        // Swapping out the stew lunch frees its portion.
        let swapping = Batches.options(for: day(2), batches: [madeBatch], pantry: [stew], plan: [stewLunch], replacing: stewLunch.id)
        #expect(swapping[0].spare == 3)
        // A lunch takes one portion, a dinner one each.
        let lunch = Batches.meal(options[1], slot: .lunch, day: day(2), household: 2)
        #expect(lunch?.title == "From the fridge: Chilli" && lunch?.servings == 1)
        #expect(Batches.meal(options[0], slot: .dinner, day: day(2), household: 2)?.servings == 2)
    }
}
