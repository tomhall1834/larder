import Foundation
import Testing
@testable import Larder

/// Logging food that wasn't planned takes it out of the larder (Tommy, 08/12).
@Suite struct LoggedFoodLarderTests {
    private let yoghurt = PantryItem(name: "Greek yoghurt", location: .fridge, quantity: 500, unit: .g)
    private let bananas = PantryItem(name: "Bananas", location: .cupboard, quantity: 4)
    private let bar = PantryItem(name: "Oat bar", location: .cupboard, quantity: 2, unit: .pack, barcode: "5000000000001")
    private var pantry: [PantryItem] { [yoghurt, bananas, bar] }

    @Test func gramsComeOffByWeight() {
        let changes = LoggedFoodLarder.changes(for: [.init(name: "Greek yoghurt", quantity: 150, unit: "g")], pantry: pantry)
        #expect(changes.count == 1)
        #expect(changes.first?.item.id == yoghurt.id)
        #expect(changes.first?.action == .reduce(to: 350))
    }

    @Test func aPortionOfSomethingCountedIsOne() {
        let changes = LoggedFoodLarder.changes(for: [.init(name: "Banana", quantity: 1, unit: "portion")], pantry: pantry)
        #expect(changes.first?.action == .reduce(to: 3))
    }

    @Test func theSameBarcodeWinsOverTheName() {
        let item = LoggedFoodLarder.Item(name: "Brand X Chewy Snack", quantity: 1, unit: "portion", barcode: "5000000000001")
        let changes = LoggedFoodLarder.changes(for: [item], pantry: pantry)
        #expect(changes.first?.item.id == bar.id)
        // A portion against packs doesn't compare, so it's left for the person to check.
        #expect(changes.first?.action == .keep)
        #expect(changes.first?.needsCheck == true)
    }

    @Test func somethingNotInTheLarderChangesNothing() {
        #expect(LoggedFoodLarder.changes(for: [.init(name: "Crisps", quantity: 25, unit: "g")], pantry: pantry).isEmpty)
    }

    @Test func staplesAreNeverTakenOff() {
        let salt = PantryItem(name: "Peanut butter", location: .cupboard, quantity: 1, staple: .have)
        #expect(LoggedFoodLarder.changes(for: [.init(name: "Peanut butter", quantity: 20, unit: "g")], pantry: [salt]).isEmpty)
    }

    @Test func photosAndThePlanAreLeftOut() {
        var draft = LogDraft(FoodCandidate(name: "Greek yoghurt", nutrition: Nutrition(kcal: 100), source: .photo(.high)))
        #expect(LoggedFoodLarder.item(draft) == nil)
        draft = LogDraft(FoodCandidate(name: "Greek yoghurt", nutrition: Nutrition(kcal: 100), source: .search, amount: .per100(unit: "g")))
        #expect(LoggedFoodLarder.item(draft) == .init(name: "Greek yoghurt", quantity: 100, unit: "g"))
    }

    @Test func usualAmountsAreRead() {
        #expect(LoggedFoodLarder.amount("40 g")! == (40, "g"))
        #expect(LoggedFoodLarder.amount("1½ portions")! == (1.5, "portion"))
        #expect(LoggedFoodLarder.amount("½ portion")! == (0.5, "portion"))
        #expect(LoggedFoodLarder.amount("1 bar") == nil)
    }

    @Test func aUsualFromARecipeTakesNothing() {
        let usual = Usual(name: "Chicken pie", kind: .meal, nutrition: Nutrition(kcal: 500), amount: "1 portion")
        #expect(LoggedFoodLarder.items(usual).count == 1)
        usual.recipeID = "pie"
        #expect(LoggedFoodLarder.items(usual).isEmpty)
    }
}

/// Logged today groups the same thing logged more than once (Tommy, 08/12).
@Suite struct LoggedGroupsTests {
    private func entry(_ name: String, _ kcal: Int, minutes: Double, amount: String? = nil) -> FoodLogEntry {
        let entry = FoodLogEntry(name: name, kcal: kcal, loggedAt: Date(timeIntervalSince1970: minutes * 60))
        entry.amount = amount
        return entry
    }

    @Test func theSameThingIsOneGroupInTheOrderFirstLogged() {
        let groups = LoggedGroups.group([entry("Flat white", 110, minutes: 30), entry("Banana", 105, minutes: 10),
                                         entry("flat white", 110, minutes: 5)])
        #expect(groups.map(\.count) == [2, 1])
        #expect(groups.first?.first?.name == "flat white")
    }

    @Test func aDifferentAmountOrPhotoEstimateStaysApart() {
        let photo = entry("Flat white", 110, minutes: 3)
        photo.confidence = "high"
        let groups = LoggedGroups.group([entry("Flat white", 110, minutes: 1, amount: "1 portion"),
                                         entry("Flat white", 110, minutes: 2, amount: "2 portions"), photo])
        #expect(groups.count == 3)
    }
}

/// + and − in Log food change the larder only when the thing is in it (Tommy, 08/12).
@Suite struct LoggedPlusMinusLarderTests {
    private let yoghurt = PantryItem(name: "Greek yoghurt", location: .fridge, quantity: 500, unit: .g)
    private let bananas = PantryItem(name: "Bananas", location: .cupboard, quantity: 4)

    private func entry(_ name: String, amount: String, source: String = UsualBook.logSource) -> FoodLogEntry {
        let entry = FoodLogEntry(name: name, kcal: 100, source: source)
        entry.amount = amount
        return entry
    }

    @Test func oneMoreTakesItOnlyWhenItsIn() throws {
        let item = try #require(LoggedFoodLarder.item(entry("Greek yoghurt", amount: "150 g")))
        #expect(LoggedFoodLarder.oneMore(item, pantry: [yoghurt, bananas]).first?.action == .reduce(to: 350))
        let crisps = try #require(LoggedFoodLarder.item(entry("Crisps", amount: "25 g")))
        #expect(LoggedFoodLarder.oneMore(crisps, pantry: [yoghurt, bananas]).isEmpty)
    }

    @Test func oneFewerPutsItBack() throws {
        let item = try #require(LoggedFoodLarder.item(entry("Banana", amount: "1 portion")))
        #expect(LoggedFoodLarder.putBack(item, pantry: [bananas])?.quantity == 5)
        #expect(LoggedFoodLarder.putBack(item, pantry: [yoghurt]) == nil)
    }

    @Test func mealsAndEstimatesAreLeftAlone() {
        #expect(LoggedFoodLarder.item(entry("Chicken pie", amount: "1 portion", source: "Recipe")) == nil)
        let estimate = entry("Greek yoghurt", amount: "150 g", source: "Search")
        estimate.confidence = "high"
        #expect(LoggedFoodLarder.item(estimate) == nil)
    }
}
