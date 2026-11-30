import Foundation
import Testing
@testable import Larder

struct PantrySortingTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9))! }
    func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: now)! }

    @Test func useBySoonestFirstThenUndatedOldestAdded() {
        let items = [
            PantryItem(name: "No date, new", location: .fridge, addedAt: day(-1)),
            PantryItem(name: "Week", location: .fridge, useBy: day(7)),
            PantryItem(name: "No date, old", location: .fridge, addedAt: day(-10)),
            PantryItem(name: "Tomorrow", location: .fridge, useBy: day(1)),
            PantryItem(name: "Past", location: .fridge, useBy: day(-2)),
        ]
        #expect(PantrySorting.sorted(items).map(\.name) == ["Past", "Tomorrow", "Week", "No date, old", "No date, new"])
    }

    @Test func sameDateBreaksTieOnName() {
        let items = [
            PantryItem(name: "leeks", location: .fridge, useBy: day(2)),
            PantryItem(name: "Bacon", location: .fridge, useBy: day(2)),
            PantryItem(name: "Item 10", location: .fridge, useBy: day(2)),
            PantryItem(name: "Item 9", location: .fridge, useBy: day(2)),
        ]
        #expect(PantrySorting.sorted(items).map(\.name) == ["Bacon", "Item 9", "Item 10", "leeks"])
    }

    @Test func groupsInFixedOrderAndSkipsEmptyLocations() {
        let items = [
            PantryItem(name: "Rice", location: .cupboard),
            PantryItem(name: "Milk", location: .fridge, useBy: day(3)),
            PantryItem(name: "Cream", location: .fridge, useBy: day(1)),
        ]
        let groups = PantrySorting.groups(items)
        #expect(groups.map(\.location) == [.fridge, .cupboard])
        #expect(groups[0].items.map(\.name) == ["Cream", "Milk"])
    }

    @Test func filtersByLocationAndSearch() {
        let items = PantryItem.samples
        #expect(PantrySorting.groups(items, location: .freezer).map(\.location) == [.freezer])
        let found = PantrySorting.groups(items, search: "CHICK").flatMap(\.items).map(\.name)
        #expect(found == ["Chicken thighs"])
        #expect(PantrySorting.groups(items, search: "  ").flatMap(\.items).count == items.count)
        #expect(PantrySorting.groups(items, search: "zzz").isEmpty)
    }

    @Test func columnsBalanceRowsAndKeepOrder() {
        func group(_ location: StorageLocation, _ count: Int) -> PantryGroup {
            PantryGroup(location: location, items: (0..<count).map { PantryItem(name: "\($0)", location: location) })
        }
        let (left, right) = PantrySorting.columns([group(.fridge, 10), group(.freezer, 4), group(.cupboard, 5)])
        #expect(left.map(\.location) == [.fridge])
        #expect(right.map(\.location) == [.freezer, .cupboard])

        let (l2, r2) = PantrySorting.columns([group(.fridge, 2), group(.freezer, 2), group(.cupboard, 9)])
        #expect(l2.map(\.location) == [.fridge, .freezer])
        #expect(r2.map(\.location) == [.cupboard])

        let (l3, r3) = PantrySorting.columns([group(.fridge, 2)])
        #expect(l3.count == 1 && r3.isEmpty)
    }

    @Test(arguments: [(-1, UseByStatus.pastDate), (0, .urgent), (1, .urgent), (2, .soon), (3, .soon), (4, .fine)])
    func useByStatus(offset: Int, expected: UseByStatus) {
        #expect(UseByStatus(useBy: day(offset), now: now, calendar: calendar) == expected)
    }

    @Test func noUseByIsFine() {
        #expect(UseByStatus(useBy: nil, now: now, calendar: calendar) == .fine)
    }

    @Test(arguments: [(-1, "Past date"), (0, "Today"), (1, "Tomorrow"), (2, "2 days"), (13, "13 days"), (14, "2 weeks"), (30, "4 weeks")])
    func useByLabel(offset: Int, expected: String) {
        #expect(UseByLabel.text(useBy: day(offset), addedAt: now, location: .fridge, now: now, calendar: calendar) == expected)
    }

    @Test func undatedLabelDependsOnLocation() {
        #expect(UseByLabel.text(useBy: nil, addedAt: now, location: .fridge, now: now, calendar: calendar) == "No date")
        #expect(UseByLabel.text(useBy: nil, addedAt: now, location: .freezer, now: now, calendar: calendar).hasPrefix("Added "))
    }

    @Test func quantityText() {
        #expect(PantryItem(name: "a", location: .fridge, quantity: 6).quantityText == "6")
        #expect(PantryItem(name: "a", location: .fridge, quantity: 1.5, unit: .l).quantityText == "1.5 l")
        #expect(PantryItem(name: "a", location: .fridge, quantity: 1, unit: .pack).quantityText == "1 pack")
        #expect(PantryItem(name: "a", location: .fridge, quantity: 2, unit: .portion).quantityText == "2 portions")
    }
}

@MainActor
struct HouseholdStoreTests {
    @Test func addUpdateDeleteRoundTrip() throws {
        let store = HouseholdStore(kind: .inMemory)
        #expect(store.loadError == nil)
        #expect(store.pantry.isEmpty)

        var item = PantryItem(name: "Leeks", location: .fridge, quantity: 2, source: .scan)
        try store.add(item)
        #expect(store.pantry == [item])

        item.quantity = 1
        item.location = .freezer
        try store.update(item)
        #expect(store.pantry.first?.quantity == 1)
        #expect(store.pantry.first?.location == .freezer)

        try store.delete(item.id)
        #expect(store.pantry.isEmpty)
    }

    @Test func addsManyIntoOneHousehold() throws {
        let store = HouseholdStore(kind: .inMemory)
        try store.add(Array(PantryItem.samples.prefix(3)))
        try store.add(PantryItem.samples[3])
        #expect(store.pantry.count == 4)
        #expect(store.householdCount == 1)
    }
}
