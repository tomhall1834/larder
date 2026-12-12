import CoreData
import Foundation
import Testing
@testable import Larder

/// The spice rack (LARD-140): staples by status, on the list when Out, never deducted.
@MainActor
@Suite struct SpiceRackTests {
    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: .now) }

    private var pasta: Recipe {
        Recipe(title: "Tomato pasta", minutes: 20, kcalPerServing: 500, servings: 2,
               ingredients: [Ingredient(name: "Penne", quantity: 200, unit: "g"),
                             Ingredient(name: "Olive oil", quantity: 1, unit: "tbsp", isStaple: true),
                             Ingredient(name: "Dried oregano", quantity: 1, unit: "tsp", isStaple: true),
                             Ingredient(name: "Ground cumin", quantity: 1, unit: "tsp")],
               method: ["Cook it."], mealTypes: [.dinner])
    }

    @Test func modelVersion7AddsStapleAndMigrates() throws {
        let v6 = HouseholdSchema.makeModel(version: 6)
        let v7 = HouseholdSchema.makeModel(version: 7)
        #expect(v6.entitiesByName["PantryItem"]?.attributesByName["staple"] == nil)
        let staple = try #require(v7.entitiesByName["PantryItem"]?.attributesByName["staple"])
        #expect(staple.isOptional)
        #expect(throws: Never.self) { try NSMappingModel.inferredMappingModel(forSourceModel: v6, destinationModel: v7) }

        let folder = FileManager.default.temporaryDirectory.appending(path: "rack-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try OldStores.make(version: 6, in: folder, titles: ["Chicken curry"])
        let store = HouseholdStore(kind: .directory(folder))
        #expect(store.loadError == nil)
        try store.setStaple("Salt", .low)
        #expect(store.staples.map(\.staple) == [.low])
    }

    @Test func staplesStayOutOfTheFridgeFreezerAndCupboardLists() {
        let pantry = PantryItem.samples + PantryItem.stapleSamples
        let names = PantrySorting.groups(pantry).flatMap(\.items).map(\.name)
        #expect(!names.contains("Salt"))
        #expect(names.contains("Basmati rice"))
    }

    @Test func outGoesOnTheListUnderStaplesAndHaveTakesItOff() throws {
        let store = HouseholdStore.preview([])
        try store.setStaple("Ground cumin", .out)
        #expect(store.shopping.map(\.name) == ["Ground cumin"])
        #expect(store.shopping.first?.aisle == .staples)
        try store.setStaple("Ground cumin", .have)
        #expect(store.shopping.isEmpty)
        #expect(store.staples.count == 1)
    }

    @Test func tickingABoughtStapleSetsItBackToHave() throws {
        let store = HouseholdStore.preview([])
        try store.setStaple("Olive oil", .out)
        let line = try #require(store.shopping.first)
        try store.setBought(line.id, true)
        #expect(store.staple(named: "olive oil")?.staple == .out) // bought, not put away yet
        try store.addBoughtToLarder([line.id])
        #expect(store.staple(named: "olive oil")?.staple == .have)
        #expect(store.pantry.count == 1)
        try store.setBought(line.id, false)
        #expect(store.staple(named: "Olive oil")?.staple == .out)
        #expect(store.pantry.count == 1)
    }

    @Test func aRecipeUsingAnOutStapleDoesNotAddItTwice() throws {
        let store = HouseholdStore.preview([PantryItem(name: "Penne", location: .cupboard, quantity: 500, unit: .g)])
        try store.setStaple("Ground cumin", .out)
        try store.addToPlan(pasta, on: today)
        try store.updateShoppingFromPlan()
        #expect(store.shopping.map(\.name) == ["Ground cumin"])
    }

    @Test func cookingNeverDeductsAStaple() {
        let pantry = [PantryItem(name: "Penne", location: .cupboard, quantity: 500, unit: .g),
                      PantryItem(name: "Ground cumin", location: .cupboard, staple: .have)]
        let changes = PantryDeduction.changes(for: pasta.ingredients, pantry: pantry)
        #expect(changes.map(\.item.name) == ["Penne"])
    }

    @Test func anOutStapleIsNotHad() {
        let cumin = Ingredient(name: "Ground cumin", quantity: 1, unit: "tsp")
        let out = [PantryItem(name: "Ground cumin", location: .cupboard, staple: .out)]
        #expect(RecipeMatching.status(of: cumin, in: out) == .buy)
        let have = [PantryItem(name: "Ground cumin", location: .cupboard, staple: .have)]
        #expect(RecipeMatching.status(of: cumin, in: have) == .have(have[0]))
    }

    @Test func checkYouHaveListsStaplesAndSkipsOnesMarkedHave() {
        let pantry = [PantryItem(name: "Olive oil", location: .cupboard, staple: .have),
                      PantryItem(name: "Ground cumin", location: .cupboard, staple: .low)]
        let checks = SpiceRack.checks(pasta.ingredients, pantry: pantry)
        #expect(checks.map(\.ingredient.name) == ["Olive oil", "Dried oregano", "Ground cumin"])
        #expect(checks.map(\.isSettled) == [true, false, false])
        #expect(SpiceRack.used(pasta.ingredients, pantry: pantry).map(\.name) == ["Olive oil", "Ground cumin"])
    }

    @Test func leftoversAndBatchPortionsAreNotStaplesToCheck() {
        let leftover = Ingredient(name: "Leftover Chilli", quantity: 1, unit: "portion", isStaple: true)
        let batch = Ingredient(name: "Soup", quantity: 1, unit: "portion", pantryID: UUID(), isStaple: true)
        #expect(SpiceRack.checks([leftover, batch], pantry: []).isEmpty)
    }

    @Test func thePickerAddsEachStapleOnceAsHave() throws {
        let store = HouseholdStore.preview([])
        try store.addStaples(["Salt", "Black pepper"])
        try store.addStaples(["salt", "Paprika"])
        #expect(store.staples.map(\.name) == ["Black pepper", "Paprika", "Salt"])
        #expect(store.staples.allSatisfy { $0.staple == .have })
    }

    @Test func aRackScanMovesCupboardSpicesIntoTheRack() throws {
        let store = HouseholdStore.preview([PantryItem(name: "Ground cumin", location: .cupboard, quantity: 1, unit: .count),
                                            PantryItem(name: "Cumin seeds", location: .fridge)])
        try store.addStaples(["Ground cumin", "Smoked paprika", "smoked paprika"])
        #expect(store.staples.map(\.name) == ["Ground cumin", "Smoked paprika"])
        #expect(store.pantry.count == 3)
    }

    @Test func aRackScanListsEachJarOnceByName() {
        let model = ScanModel(location: .cupboard, rack: true, service: FixtureFridgeScanService(delay: .zero))
        model.items = [ScannedItem(name: "Paprika", quantity: 1, unit: .count, isConfident: true),
                       ScannedItem(name: " paprika ", quantity: 1, unit: .count, isConfident: true),
                       ScannedItem(name: "", quantity: 1, unit: .count, isConfident: false),
                       ScannedItem(name: "Bay leaves", quantity: 1, unit: .count, isConfident: true)]
        #expect(model.stapleNames == ["Paprika", "Bay leaves"])
    }

    @Test func longerVideosGiveMoreFramesUpToSixteen() {
        #expect(VideoFrames.times(seconds: 12, count: VideoFrames.maxFrames).count == 8)
        #expect(VideoFrames.times(seconds: 45, count: VideoFrames.maxFrames).count == 16)
    }
}
