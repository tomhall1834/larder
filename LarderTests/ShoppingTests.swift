import Foundation
import Testing
@testable import Larder

private let london: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/London")!
    return calendar
}()
private let now = london.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 18))!
private let days = WeekPlan.days(from: now, calendar: london)

private func planned(_ index: Int, _ title: String, _ ingredients: [Ingredient], cooked: Bool = false) -> PlanEntry {
    PlanEntry(day: days[index], recipe: Recipe(title: title, ingredients: ingredients, method: ["Cook."]),
              cookedAt: cooked ? now : nil)
}

struct ShoppingAisleTests {
    @Test(arguments: [
        ("Puff pastry", ShoppingAisle.chilled), ("Double cream", .chilled), ("Eggs", .chilled),
        ("Chicken thighs", .fresh), ("Leeks", .fresh), ("Salmon fillets", .fresh), ("New potatoes", .fresh),
        ("Chicken stock cubes", .cupboard), ("Basmati rice", .cupboard), ("Coconut milk", .cupboard),
        ("Butter beans", .cupboard), ("Black pepper", .cupboard), ("Frozen peas", .frozen),
        ("Washing-up liquid", .other),
    ])
    func classifies(_ name: String, aisle: ShoppingAisle) {
        #expect(ShoppingAisle.classify(name) == aisle)
    }
}

struct ShoppingPlannerTests {
    @Test func buysWhatThePantryDoesNotHave() {
        let plan = [planned(0, "Pie", [
            Ingredient(name: "Chicken thighs", quantity: 4, unit: "count"),
            Ingredient(name: "Puff pastry", quantity: 1, unit: "sheet"),
            Ingredient(name: "Double cream", quantity: 150, unit: "ml"),
            Ingredient(name: "Salt and pepper", isStaple: true),
        ])]
        let pantry = [PantryItem(name: "Chicken thighs", location: .fridge, quantity: 6),
                      PantryItem(name: "Double cream", location: .fridge, quantity: 300, unit: .ml)]
        let result = ShoppingPlanner.plan(plan, pantry: pantry, days: days, calendar: london)
        #expect(result.needs.map(\.name) == ["Puff pastry"])
        #expect(result.needs[0].aisle == .chilled)
        #expect(result.needs[0].note == "Monday · Pie")
        #expect(result.covered == ["chicken thighs", "double cream"])
    }

    @Test func addsUpAcrossMealsAndBuysOnlyTheShortfall() {
        let plan = [
            planned(0, "Frittata", [Ingredient(name: "Eggs", quantity: 6, unit: "count")]),
            planned(3, "Pancakes", [Ingredient(name: "Egg", quantity: 3, unit: "count"),
                                    Ingredient(name: "Flour", quantity: 0.2, unit: "kg")]),
            planned(4, "Cake", [Ingredient(name: "Flour", quantity: 250, unit: "g")]),
        ]
        let pantry = [PantryItem(name: "Eggs", location: .fridge, quantity: 4),
                      PantryItem(name: "Plain flour", location: .cupboard, quantity: 100, unit: .g)]
        let result = ShoppingPlanner.plan(plan, pantry: pantry, days: days, calendar: london)
        let eggs = try? #require(result.needs.first { $0.key == "egg" })
        #expect(eggs?.quantity == 5)
        #expect(eggs?.note == "Mon, Thu · you have some")
        let flour = try? #require(result.needs.first { $0.key == "flour" })
        #expect(flour?.unit == "kg")
        #expect(flour?.quantity == 0.35)
    }

    @Test func skipsCookedMealsSkippedDaysAndOtherWeeks() {
        var lastWeek = planned(0, "Old", [Ingredient(name: "Leeks", quantity: 2)])
        lastWeek.day = london.date(byAdding: .day, value: -3, to: days[0])!
        var nextWeek = planned(0, "Later", [Ingredient(name: "Lamb", quantity: 1)])
        nextWeek.day = london.date(byAdding: .day, value: 8, to: days[0])!
        let plan = [
            planned(0, "Done", [Ingredient(name: "Pastry", quantity: 1)], cooked: true),
            PlanEntry(day: days[1], recipe: nil, note: "Out"),
            lastWeek, nextWeek,
        ]
        #expect(ShoppingPlanner.plan(plan, pantry: [], days: days, calendar: london).needs.isEmpty)
    }

    @Test func somethingInWithUnitsWeCannotCompareCountsAsCovered() {
        let plan = [planned(0, "Pie", [Ingredient(name: "Butter", quantity: 20, unit: "g")])]
        let pantry = [PantryItem(name: "Butter", location: .fridge, quantity: 1, unit: .pack)]
        let result = ShoppingPlanner.plan(plan, pantry: pantry, days: days, calendar: london)
        #expect(result.needs.isEmpty)
        #expect(result.covered == ["butter"])
    }

    @Test func roundsWholeThingsUp() {
        #expect(ShoppingPlanner.roundUp(1.2, unit: "count") == 2)
        #expect(ShoppingPlanner.roundUp(0.3, unit: "pack") == 1)
        #expect(ShoppingPlanner.roundUp(123, unit: "g") == 125)
        #expect(ShoppingPlanner.roundUp(0.3, unit: "sheet") == 0.5)
    }
}

struct ShoppingDiffTests {
    func need(_ name: String, _ quantity: Double? = 1, note: String = "Monday · Pie") -> ShoppingNeed {
        ShoppingNeed(name: name, quantity: quantity, unit: "count", aisle: ShoppingAisle.classify(name), note: note)
    }

    @Test func addsNewNeeds() {
        let changes = ShoppingDiff.changes(needs: [need("Leeks", 2)], existing: [], now: now)
        #expect(changes.inserts.map(\.name) == ["Leeks"])
        #expect(changes.inserts[0].origin == .plan)
        #expect(changes.inserts[0].quantity == 2)
    }

    @Test func updatesChangedAmountsAndLeavesUnchangedOnesAlone() {
        let leeks = ShoppingItem(name: "Leeks", quantity: 2, aisle: .fresh, note: "Monday · Pie", origin: .plan)
        let pastry = ShoppingItem(name: "Puff pastry", quantity: 1, aisle: .chilled, note: "Monday · Pie", origin: .plan)
        let changes = ShoppingDiff.changes(needs: [need("Leeks", 3), need("Puff pastry", 1)],
                                           existing: [leeks, pastry], now: now)
        #expect(changes.updates.map(\.id) == [leeks.id])
        #expect(changes.updates[0].quantity == 3)
        #expect(changes.inserts.isEmpty)
        #expect(changes.deletes.isEmpty)
    }

    @Test func removesPlanItemsNoLongerNeeded() {
        let old = ShoppingItem(name: "Salmon", aisle: .fresh, origin: .plan)
        let dismissed = ShoppingItem(name: "Parmesan", aisle: .chilled, origin: .plan, isDismissed: true)
        let changes = ShoppingDiff.changes(needs: [], existing: [old, dismissed], now: now)
        #expect(Set(changes.deletes) == [old.id, dismissed.id])
    }

    @Test func swipedAwayItemsStayHiddenWhileStillNeeded() {
        let dismissed = ShoppingItem(name: "Parmesan", aisle: .chilled, origin: .plan, isDismissed: true)
        let changes = ShoppingDiff.changes(needs: [need("Parmesan")], existing: [dismissed], now: now)
        #expect(changes.inserts.isEmpty)
        #expect(changes.deletes.isEmpty)
        #expect(changes.updates.allSatisfy { $0.isDismissed })
    }

    @Test func typedInAndBoughtItemsAreNeverTouchedAndBlockDuplicates() {
        let typed = ShoppingItem(name: "Leeks", quantity: 5, aisle: .fresh, origin: .manual)
        let bought = ShoppingItem(name: "Puff pastry", aisle: .chilled, origin: .plan, boughtAt: now)
        let changes = ShoppingDiff.changes(needs: [need("Leek", 2), need("Puff pastry")], existing: [typed, bought], now: now)
        #expect(changes.isEmpty)
    }
}

struct PantryRestockTests {
    @Test func boughtItemsBecomePantryItemsInTheRightPlace() {
        let pastry = ShoppingItem(name: "Puff pastry", quantity: 1, unit: "sheet", aisle: .chilled).pantryItem(now: now)
        #expect(pastry.location == .fridge)
        #expect(pastry.quantity == 1)
        #expect(pastry.unit == .pack)
        #expect(pastry.source == .shopping)

        let rice = ShoppingItem(name: "Rice", quantity: 500, unit: "g", aisle: .cupboard).pantryItem(now: now)
        #expect(rice.location == .cupboard)
        #expect((rice.quantity, rice.unit) == (500, .g))

        let peas = ShoppingItem(name: "Frozen peas", aisle: .frozen).pantryItem(now: now)
        #expect(peas.location == .freezer)
        #expect((peas.quantity, peas.unit) == (1, .count))

        let stock = ShoppingItem(name: "Stock", quantity: 50, unit: "cl", aisle: .cupboard).pantryItem(now: now)
        #expect((stock.quantity, stock.unit) == (500, .ml))
    }
}

@MainActor
struct ShoppingStoreTests {
    @Test func tickingIsBoughtOnlyAndAddToLarderPutsItAway() throws {
        let store = HouseholdStore(kind: .inMemory)
        try store.addToShopping([ShoppingItem(name: "Leeks", quantity: 2, aisle: .fresh)])
        let id = try #require(store.shopping.first?.id)

        try store.setBought(id, true)
        #expect(store.shopping[0].isBought)
        #expect(store.pantry.isEmpty) // to be scanned in, or added below

        try store.addBoughtToLarder([id])
        let added = try #require(store.pantry.first)
        #expect(added.name == "Leeks")
        #expect(added.quantity == 2)
        #expect(added.location == .fridge)

        try store.addBoughtToLarder([id]) // adding twice doesn't add twice
        #expect(store.pantry.count == 1)

        try store.setBought(id, false)
        #expect(store.pantry.isEmpty)
        #expect(!store.shopping[0].isBought)
    }

    @Test func updateFromPlanThenCookingClearsTheNeed() throws {
        let store = HouseholdStore(kind: .inMemory)
        try store.addToPlan(Recipe.samples[0], on: .now)
        try store.updateShoppingFromPlan()
        #expect(store.shopping.contains { $0.name == "Puff pastry" })
        #expect(store.shopping.allSatisfy { $0.origin == .plan })

        // Swipe one away: it stays hidden after another update.
        let pastry = try #require(store.shopping.first { $0.name == "Puff pastry" })
        try store.removeFromShopping(pastry.id)
        try store.updateShoppingFromPlan()
        #expect(store.shopping.first { $0.name == "Puff pastry" }?.isDismissed == true)

        // Cooked: nothing left to buy for it.
        try store.cooked(changes: [], planEntry: store.plan[0].id)
        try store.updateShoppingFromPlan()
        #expect(store.shopping.isEmpty)
    }

    @Test func addMissingSkipsWhatsAlreadyOnTheList() throws {
        let store = HouseholdStore(kind: .inMemory)
        #expect(try store.addToShopping([ShoppingItem(name: "Parmesan", aisle: .chilled)]) == 1)
        #expect(try store.addToShopping([ShoppingItem(name: "parmesan", aisle: .chilled)]) == 0)
        try store.clearBought()
        #expect(store.shopping.count == 1)
    }
}

struct ReminderPlannerTests {
    func reminder(_ id: String, _ title: String, completed: Bool = false, ours: Bool = true) -> ReminderSnapshot {
        ReminderSnapshot(externalID: id, title: title, notes: ours ? "Monday\n\(ReminderPlanner.marker)" : "From the shop",
                         isCompleted: completed)
    }

    @Test func createsRemindersForNewItemsOnly() {
        let new = ShoppingItem(name: "Leeks", quantity: 2, aisle: .fresh)
        let linked = ShoppingItem(name: "Eggs", quantity: 6, aisle: .chilled, reminderID: "r1")
        let bought = ShoppingItem(name: "Milk", aisle: .chilled, boughtAt: now)
        let actions = ReminderPlanner.actions(items: [new, linked, bought], reminders: [reminder("r1", "Eggs, 6")])
        #expect(actions.create == [new.id])
        #expect(actions.retitle.isEmpty)
    }

    @Test func tickedInRemindersMeansBought() {
        let item = ShoppingItem(name: "Eggs", aisle: .chilled, reminderID: "r1")
        let actions = ReminderPlanner.actions(items: [item], reminders: [reminder("r1", "Eggs", completed: true)])
        #expect(actions.bought == [item.id])
    }

    @Test func tickedInLarderTicksTheReminder() {
        let item = ShoppingItem(name: "Eggs", aisle: .chilled, boughtAt: now, reminderID: "r1")
        let actions = ReminderPlanner.actions(items: [item], reminders: [reminder("r1", "Eggs")])
        #expect(actions.complete == ["r1"])
        #expect(actions.bought.isEmpty)
    }

    @Test func retitlesOnlyLarderRemindersWhenTheAmountChanges() {
        let mine = ShoppingItem(name: "Eggs", quantity: 12, aisle: .chilled, reminderID: "r1")
        let theirs = ShoppingItem(name: "Milk", quantity: 2, unit: "l", aisle: .chilled, reminderID: "r2")
        let actions = ReminderPlanner.actions(items: [mine, theirs],
                                              reminders: [reminder("r1", "Eggs, 6"), reminder("r2", "Milk", ours: false)])
        #expect(actions.retitle == [ReminderRetitle(externalID: "r1", title: "Eggs, 12")])
    }

    @Test func neverRemovesThePersonsOwnRemindersOrTickedOnes() {
        let actions = ReminderPlanner.actions(items: [], reminders: [
            reminder("mine-open", "Salmon"),
            reminder("mine-ticked", "Pastry", completed: true),
            reminder("theirs", "Birthday card", ours: false),
        ])
        #expect(actions.remove == ["mine-open"])
    }

    @Test func swipedAwayItemsLoseTheirReminder() {
        let dismissed = ShoppingItem(name: "Parmesan", aisle: .chilled, origin: .plan, isDismissed: true, reminderID: "r1")
        let actions = ReminderPlanner.actions(items: [dismissed], reminders: [reminder("r1", "Parmesan")])
        #expect(actions.remove == ["r1"])
    }

    @Test func aReminderDeletedInRemindersIsNotMadeAgain() {
        let item = ShoppingItem(name: "Eggs", aisle: .chilled, reminderID: "gone")
        let actions = ReminderPlanner.actions(items: [item], reminders: [])
        #expect(actions == ReminderActions())
    }

    @Test func notesCarryTheMarker() {
        let notes = ReminderPlanner.notes(for: ShoppingItem(name: "Eggs", aisle: .chilled, note: "Tuesday · Frittata"))
        #expect(notes == "Tuesday · Frittata\n\(ReminderPlanner.marker)")
    }
}

struct KitchenTests {
    @Test func useSoonLabels() {
        func day(_ offset: Int) -> Date { london.date(byAdding: .day, value: offset, to: now)! }
        #expect(KitchenText.useSoonLabel(day(1), now: now, calendar: london) == "Use by tomorrow")
        #expect(KitchenText.useSoonLabel(day(0), now: now, calendar: london) == "Use by today")
        #expect(KitchenText.useSoonLabel(day(3), now: now, calendar: london) == "3 days")
        #expect(KitchenText.useSoonLabel(day(-1), now: now, calendar: london) == "Past its date")
    }

    @Test func columnSplitBalancesRows() {
        #expect(ColumnSplit.index([4, 4, 4, 4]) == 2)
        #expect(ColumnSplit.index([10, 3, 3]) == 1)
        #expect(ColumnSplit.index([3]) == 1)
    }
}

@MainActor
struct ShoppingBoughtTests {
    @Test func addToLarderStraightFromTheListMarksItBought() throws {
        let store = HouseholdStore(kind: .inMemory)
        try store.addToShopping([ShoppingItem(name: "Milk", aisle: .fresh)])
        let id = try #require(store.shopping.first?.id)
        try store.addBoughtToLarder([id])
        #expect(store.shopping[0].isBought)
        #expect(store.pantry.map(\.name) == ["Milk"])
    }

    @Test func clearingKeepsABoughtPlanItemOffTheList() throws {
        let store = HouseholdStore(kind: .inMemory)
        let item = ShoppingItem(name: "Leeks", aisle: .fresh, origin: .plan)
        try store.addToShopping([item])
        let id = try #require(store.shopping.first?.id)
        try store.setBought(id, true)
        try store.clearBought()
        #expect(store.shopping.filter(\.isActive).isEmpty)
        #expect(store.shopping.filter(\.isBought).isEmpty)
    }
}
