import Foundation
import Testing
@testable import Larder

/// LARD-112: "Cooked it" offers part-used amounts, not only "used it all" or "no change".
@Suite struct CookedItAmountsTests {
    private func change(_ item: PantryItem, suggested: PantryChange.Action = .useUp) -> PantryChange {
        PantryChange(item: item, usedText: "2 fillets", action: suggested, suggested: suggested, needsCheck: false)
    }

    /// Tommy's case: two salmon fillets, the recipe said all of them, he used one.
    @Test func halfTheSalmonCanBeLeft() {
        let salmon = change(PantryItem(name: "Salmon fillets", location: .fridge, quantity: 2))
        let options = salmon.options
        #expect(options.first?.label == "Used it all")
        #expect(options.last?.action == .keep)
        #expect(options.contains { $0.action == .reduce(to: 1) && $0.label == "About half left (1)" })
        #expect(options.contains { $0.action == .reduce(to: 1.5) })
        // A quarter of 2 is 0.5: still offered, once.
        #expect(options.filter { $0.action == .reduce(to: 0.5) }.count == 1)
    }

    @Test func gramsGetEveryFractionAndTheRecipesAmountFirst() {
        let rice = change(PantryItem(name: "Rice", location: .cupboard, quantity: 1000, unit: .g), suggested: .reduce(to: 750))
        let actions = rice.options.map(\.action)
        #expect(actions == [.useUp, .reduce(to: 750), .reduce(to: 500), .reduce(to: 250), .keep])
        #expect(rice.options[1].label.hasSuffix("left (what the recipe used)"))
    }

    @Test func oneThingLeavesOnlyHalf() {
        let lemon = change(PantryItem(name: "Lemon", location: .fridge, quantity: 1))
        #expect(lemon.options.map(\.action) == [.useUp, .reduce(to: 0.5), .keep])
    }

    @Test func aTypedAmountLeft() {
        let milk = change(PantryItem(name: "Milk", location: .fridge, quantity: 2000, unit: .ml))
        #expect(milk.action(left: 600) == .reduce(to: 600))
        #expect(milk.action(left: 0) == .useUp)
        #expect(milk.action(left: 2) == .useUp)
        #expect(milk.action(left: 2000) == .keep)
        #expect(milk.action(left: .nan) == .useUp)
    }
}
