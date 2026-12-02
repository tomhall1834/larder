import Foundation
import Testing
@testable import Larder

/// LARD-71: "Use 1", amounts, removing and undo.
@Suite struct PantryUseTests {
    private func item(_ quantity: Double, _ unit: PantryUnit) -> PantryItem {
        var item = PantryItem(name: "Test", location: .fridge)
        item.quantity = quantity
        item.unit = unit
        return item
    }

    @Test(arguments: [
        (PantryUnit.count, 6.0, 5.0), (.pack, 2, 1), (.portion, 3, 2),
        (.g, 500, 400), (.ml, 1000, 900), (.kg, 1, 0.9), (.l, 2, 1.9),
    ])
    func useOneOnEachUnit(unit: PantryUnit, start: Double, left: Double) {
        let before = item(start, unit)
        #expect(PantryUse.use(PantryUse.step(for: unit), of: before) == .updated({ var i = before; i.quantity = left; return i }()))
    }

    @Test func buttonSaysWhatItTakes() {
        #expect(PantryUse.buttonTitle(for: .count) == "−1")
        #expect(PantryUse.buttonTitle(for: .g) == "−100 g")
        #expect(PantryUse.buttonTitle(for: .l) == "−0.1 l")
    }

    @Test func longPressOffersAmountsBelowWhatsThere() {
        #expect(PantryUse.choices(for: item(6, .count)) == [1, 2, 3])
        #expect(PantryUse.choices(for: item(2, .count)) == [1])
        #expect(PantryUse.choices(for: item(500, .g)) == [50, 100, 200, 250])
        if case .updated(let after) = PantryUse.use(250, of: item(500, .g)) {
            #expect(after.quantity == 250)
        } else {
            Issue.record("Expected some left")
        }
    }

    @Test func usingTheLastAsksToRemove() {
        #expect(PantryUse.use(1, of: item(1, .count)) == .usedUp)
        #expect(PantryUse.use(100, of: item(80, .g)) == .usedUp)
        #expect(PantryUse.use(6, of: item(6, .count)) == .usedUp)
    }

    @MainActor
    @Test func removeSeveralAndUndo() throws {
        let store = HouseholdStore.preview()
        let all = store.pantry
        let gone = Array(all.prefix(3))
        try store.delete(gone.map(\.id))
        #expect(store.pantry.count == all.count - 3)
        try store.restore(gone)
        #expect(Set(store.pantry.map(\.id)) == Set(all.map(\.id)))
    }

    @MainActor
    @Test func undoPutsTheAmountBack() throws {
        let store = HouseholdStore.preview()
        let before = try #require(store.pantry.first { $0.unit == .count && $0.quantity > 1 })
        guard case .updated(let after) = PantryUse.use(1, of: before) else { Issue.record("Expected some left"); return }
        try store.update(after)
        #expect(store.pantry.first { $0.id == before.id }?.quantity == before.quantity - 1)
        try store.restore([before])
        #expect(store.pantry.first { $0.id == before.id }?.quantity == before.quantity)
    }

    @MainActor
    @Test func removingAnItemChangesTheIdeasFingerprint() throws {
        let store = HouseholdStore.preview()
        let before = PantryFingerprint.of(store.pantry)
        try store.delete(store.pantry[0].id)
        #expect(PantryFingerprint.of(store.pantry) != before)
    }
}
