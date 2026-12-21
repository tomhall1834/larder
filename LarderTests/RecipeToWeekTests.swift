import Foundation
import Testing
@testable import Larder

/// Adding a recipe to the week, and larder removals putting planned meals' food back on the list (Tommy, 21/12).
@MainActor
struct RecipeToWeekTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()

    @Test func messagesNameTheDayAndTheShopping() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 10))!
        let wednesday = calendar.date(byAdding: .day, value: 2, to: now)!
        let item = ShoppingItem(name: "Onion", quantity: 1, unit: "count", aisle: .fresh, note: nil, origin: .plan)
        #expect(AddToWeekText.message(day: now, slot: .dinner, shopping: ShoppingChanges(inserts: [item]), now: now, calendar: calendar)
                == "Added to today's dinner. 1 thing on the shopping list.")
        #expect(AddToWeekText.message(day: wednesday, slot: .lunch, shopping: ShoppingChanges(), now: now, calendar: calendar)
                == "Added to Wednesday's lunch. You have everything, or it's already on the list.")
        #expect(AddToWeekText.day(calendar.date(byAdding: .day, value: 1, to: now)!, now: now, calendar: calendar) == "Tomorrow")
    }

    @Test func larderNoteNamesWhatWentOnTheList() {
        func item(_ name: String) -> ShoppingItem {
            ShoppingItem(name: name, quantity: 1, unit: "count", aisle: .fresh, note: nil, origin: .plan)
        }
        #expect(PantryShoppingNote.text(ShoppingChanges()) == "")
        #expect(PantryShoppingNote.text(ShoppingChanges(inserts: [item("Leeks")])) == " · Leeks on the shopping list for your plan")
        #expect(PantryShoppingNote.text(ShoppingChanges(inserts: [item("Leeks"), item("Eggs"), item("Milk")]))
                == " · Leeks and 2 more on the shopping list for your plan")
    }

    @Test func removingSomethingAPlannedMealNeedsPutsItOnTheList() throws {
        let store = HouseholdStore.preview([])
        let leeks = PantryItem(name: "Leeks", location: .fridge, quantity: 2, unit: .count)
        try store.add(leeks)
        let recipe = Recipe(title: "Leek soup", servings: 2,
                            ingredients: [Ingredient(name: "Leeks", quantity: 2, unit: "count")], method: ["Cook."])
        try store.addToPlan(recipe, on: .now)
        _ = try store.updateShoppingFromPlan()
        #expect(!store.shopping.contains { $0.isActive && $0.name.lowercased() == "leeks" })

        let changes = try store.delete(leeks.id)
        #expect(changes.inserts.map { $0.name.lowercased() } == ["leeks"])
        #expect(store.shopping.contains { $0.isActive && $0.name.lowercased() == "leeks" })

        // Undo puts them back in the larder and takes them off the list.
        try store.restore([leeks])
        #expect(!store.shopping.contains { $0.isActive && $0.name.lowercased() == "leeks" })
    }
}
