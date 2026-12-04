import CoreData
import Foundation
import Testing
@testable import Larder

/// LARD-75: thumbs up or down after "Cooked it".
@MainActor
@Suite struct MealRatingTests {
    private func recipe(_ title: String) -> Recipe {
        Recipe(title: title, minutes: 20, kcalPerServing: 400, servings: 2,
               ingredients: [Ingredient(name: "Eggs", quantity: 2, unit: "count")], method: ["Cook."])
    }

    // MARK: Saving

    @Test func ratingIsSavedChangedAndCleared() throws {
        let store = HouseholdStore(kind: .inMemory)
        let day = WeekPlan.days()[0]
        try store.addToPlan(recipe("Omelette"), on: day)
        let planned = try #require(store.plan.first?.recipe)
        #expect(planned.rating == nil)

        try store.setRating(.up, for: planned)
        #expect(store.plan.first?.recipe?.rating == .up)
        try store.setRating(.down, for: planned)
        #expect(store.plan.first?.recipe?.rating == .down)
        try store.setRating(nil, for: planned)
        #expect(store.plan.first?.recipe?.rating == nil)
    }

    @Test func ratingCoversEveryCopyOfTheMealAndSurvivesPlanningAgain() throws {
        let store = HouseholdStore(kind: .inMemory)
        let days = WeekPlan.days()
        try store.addToPlan(recipe("Omelette"), on: days[0])
        try store.addToPlan(recipe("Omelette"), on: days[1]) // a second copy, new id
        try store.setRating(.up, for: try #require(store.plan.first?.recipe))
        #expect(store.plan.allSatisfy { $0.recipe?.rating == .up })

        // Planning the rated recipe again (from Plan my week) keeps the rating.
        let rated = try #require(store.plan.first?.recipe)
        try store.addToPlan(rated, on: days[2])
        #expect(WeekPlan.rows(store.plan, slot: .dinner, days: days)[2]?.recipe?.rating == .up)
    }

    // MARK: Migration

    /// Writes a store with the version 1 model (before ratings), as on a phone from before LARD-75.
    private func makeVersion1Store(in folder: URL) throws {
        #expect(HouseholdSchema.makeModel(version: 1).entitiesByName["Recipe"]?.attributesByName["rating"] == nil)
        try OldStores.make(version: 1, in: folder, titles: ["Chicken curry"])
    }

    @Test func version1StoreOpensWithMealsUnrated() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "larder-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try makeVersion1Store(in: folder)

        let store = HouseholdStore(kind: .directory(folder))
        #expect(store.loadError == nil)
        let entry = try #require(store.plan.first)
        #expect(entry.recipe?.title == "Chicken curry")
        #expect(entry.cookedAt != nil)
        #expect(entry.recipe?.rating == nil)

        // And it can be rated after migrating.
        try store.setRating(.up, for: try #require(entry.recipe))
        #expect(store.plan.first?.recipe?.rating == .up)

        // No temporary migration files are left behind.
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
            .filter { $0.hasPrefix("migrating-") }
        #expect(leftovers.isEmpty)

        // The file is now the current version, and opening again doesn't migrate twice.
        let url = folder.appending(path: "Household-private.sqlite")
        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: url)
        #expect(HouseholdSchema.model.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata))
        #expect(throws: Never.self) { try HouseholdSchema.migrateIfNeeded(storeAt: url) }
    }

    @Test func modelVersionsDifferOnlyByTheRating() {
        let v1 = HouseholdSchema.makeModel(version: 1)
        let v2 = HouseholdSchema.makeModel(version: 2)
        #expect(HouseholdSchema.currentVersion >= 2)
        #expect(v2.entitiesByName["Recipe"]?.attributesByName["rating"]?.isOptional == true)
        #expect(Set(v1.entitiesByName.keys) == Set(v2.entitiesByName.keys))
        #expect(throws: Never.self) { try NSMappingModel.inferredMappingModel(forSourceModel: v1, destinationModel: v2) }
    }

    // MARK: Plan my week

    private func cooked(_ recipe: Recipe, rating: MealRating?, daysAgo: Int) -> PlanEntry {
        var rated = recipe
        rated.rating = rating
        let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Calendar.current.startOfDay(for: .now))!
        return PlanEntry(day: date, recipe: rated, cookedAt: date)
    }

    @Test func draftUsesLikedThenUnratedNeverDisliked() {
        let plan = [cooked(recipe("Unrated stew"), rating: nil, daysAgo: 9),
                    cooked(recipe("Disliked soup"), rating: .down, daysAgo: 10),
                    cooked(recipe("Liked pie"), rating: .up, daysAgo: 20)]
        #expect(WeekDrafter.reusable(from: plan).map(\.title) == ["Liked pie", "Unrated stew"])
        #expect(WeekDrafter.disliked(plan) == [WeekDrafter.key("Disliked soup")])

        let days = WeekPlan.days().prefix(3).map { DraftDay(day: $0) }
        let filled = WeekDrafter.fill(Array(days), favourites: WeekDrafter.reusable(from: plan), pantry: [], exclude: WeekDrafter.disliked(plan))
        #expect(filled.map { $0.recipe?.title } == ["Liked pie", "Unrated stew", nil])
        #expect(filled.map(\.reason) == [.liked, .favourite, nil])
    }

    @Test func dislikedMealsCanStillBePickedByHand() async {
        let model = WeekDraftModel(service: FixtureMealIdeasService(delay: .zero),
                                   defaults: UserDefaults(suiteName: "MealRatingTests-\(UUID().uuidString)")!)
        model.options.skipped = []
        let plan = [cooked(recipe("Disliked soup"), rating: .down, daysAgo: 10)]
        model.start(week: Array(WeekPlan.days().prefix(1)), plan: plan, pantry: [], savedIdeas: [recipe("Disliked soup")])
        for _ in 0..<200 where model.isDrafting { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.days.first?.recipe?.title != "Disliked soup")
        #expect(model.pickable(for: .dinner).contains { $0.recipe.title == "Disliked soup" })
        #expect(model.alternatives(for: DraftKey(day: WeekPlan.days()[0], slot: .dinner)).allSatisfy { $0.recipe.title != "Disliked soup" })
    }

    // MARK: Meal ideas

    @Test func ideasAvoidDislikedMeals() async {
        let model = IdeasModel(service: FixtureMealIdeasService(delay: .zero), cache: IdeasCache(file: nil),
                               spend: ClaudeSpendLedger(defaults: UserDefaults(suiteName: "MealRatingTests-\(UUID().uuidString)")!))
        model.avoidTitles = ["Spinach & cheddar frittata"]
        model.open(pantry: PantryItem.samples)
        for _ in 0..<200 where model.isLoading { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(!model.ideas.isEmpty)
        #expect(!model.ideas.contains { $0.title == "Spinach & cheddar frittata" })

        let message = IdeasPrompt.userMessage(IdeasRequest(pantry: [], avoid: ["Disliked soup"]), pantryText: "")
        #expect(message.contains("never suggest these"))
        #expect(message.contains("- Disliked soup"))
    }
}

/// LARD-87: protein, carbs and fat a serving, stored in household model version 4.
@MainActor
@Suite struct MacrosTests {
    @Test func version3StoreOpensWithMacrosUnknownAndCanSaveThem() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "larder-macros-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(HouseholdSchema.makeModel(version: 3).entitiesByName["Recipe"]?.attributesByName["proteinG"] == nil)
        try OldStores.make(version: 3, in: folder, titles: ["Fish pie"])

        let store = HouseholdStore(kind: .directory(folder))
        #expect(store.loadError == nil)
        var recipe = try #require(store.plan.first?.recipe)
        #expect(recipe.title == "Fish pie")
        #expect(recipe.proteinG == nil && recipe.macrosText == nil)

        recipe.kcalPerServing = 600
        recipe.proteinG = 35; recipe.carbsG = 50; recipe.fatG = 25
        try store.addToPlan(recipe, on: WeekPlan.days()[1])
        let saved = try #require(store.plan.first { $0.recipe?.proteinG != nil }?.recipe)
        #expect(saved.macrosText == "~35 g protein · 50 g carbs · 25 g fat")
    }

    @Test func modelVersion4OnlyAddsOptionalDefaultedMacros() throws {
        let v3 = HouseholdSchema.makeModel(version: 3)
        let v4 = HouseholdSchema.makeModel(version: 4)
        let added = Set(v4.entitiesByName["Recipe"]!.attributesByName.keys).subtracting(v3.entitiesByName["Recipe"]!.attributesByName.keys)
        #expect(added == ["proteinG", "carbsG", "fatG"])
        for name in added {
            let attribute = try #require(v4.entitiesByName["Recipe"]?.attributesByName[name])
            #expect(attribute.isOptional || attribute.defaultValue != nil)
        }
        #expect(throws: Never.self) { try NSMappingModel.inferredMappingModel(forSourceModel: v3, destinationModel: v4) }
    }

    @Test func fullRecipeReplyCarriesMacrosAndBadOnesAreDropped() throws {
        let outline = Recipe(title: "Pie", ingredients: [], method: [])
        let reply = #"{"minutes":40,"kcal_per_serving":600,"protein_g":35.26,"carbs_g":-4,"fat_g":"lots","servings":2,"ingredients":[{"name":"Fish","quantity":400,"unit":"g","pantry_id":null,"staple":false}],"method":["Bake it."]}"#
        let recipe = try RecipeDetailParser.parse(reply, outline: outline, pantryIDs: [:], servings: 2)
        #expect(recipe.proteinG == 35.3)
        #expect(recipe.carbsG == nil && recipe.fatG == nil)
        #expect(recipe.macrosText == nil)
    }

    @Test func cookedItLogsMacrosForWhatWasEaten() throws {
        let pie = Recipe(title: "Pie", kcalPerServing: 600, ingredients: [], method: [], proteinG: 30, carbsG: 50, fatG: 20)
        let entry = try #require(BackdatedCooking.logEntry(for: pie, slot: .dinner, at: .now, portions: 1.5))
        #expect(entry.kcal == 900)
        #expect(entry.proteinG == 45 && entry.carbsG == 75 && entry.fatG == 30)
        #expect(Leftovers.recipe(of: pie, servings: 2).proteinG == 30)
        // A recipe from before still logs its calories.
        let old = Recipe(title: "Old", kcalPerServing: 500, ingredients: [], method: [])
        #expect(BackdatedCooking.logEntry(for: old, slot: .dinner, at: .now)?.proteinG == 0)
    }
}
