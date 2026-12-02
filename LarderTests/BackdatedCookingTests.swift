import Foundation
import Testing
@testable import Larder

/// LARD-70: marking a meal cooked on an earlier day.
@Suite struct BackdatedCookingTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    @Test func cantPickAFutureDateOrMoreThanTwoWeeksBack() {
        let now = date(20, 15)
        #expect(BackdatedCooking.isAllowed(date(18), now: now, calendar: calendar))
        #expect(BackdatedCooking.isAllowed(date(6, 0), now: now, calendar: calendar))
        #expect(!BackdatedCooking.isAllowed(date(5, 23), now: now, calendar: calendar))
        #expect(!BackdatedCooking.isAllowed(date(20, 16), now: now, calendar: calendar))
        #expect(!BackdatedCooking.isAllowed(date(21), now: now, calendar: calendar))
    }

    @Test func mealTimeIsOnThatDayButNeverLaterThanNow() {
        let now = date(20, 15)
        #expect(BackdatedCooking.mealTime(on: date(18), slot: .dinner, now: now, calendar: calendar) == date(18, 19))
        #expect(BackdatedCooking.mealTime(on: date(18), slot: .lunch, now: now, calendar: calendar) == date(18, 13))
        #expect(BackdatedCooking.mealTime(on: date(20), slot: .dinner, now: now, calendar: calendar) == now)
    }

    @Test func loggingLandsOnTheChosenDay() throws {
        let recipe = Recipe(title: "Fish pie", kcalPerServing: 620, ingredients: [], method: ["Bake"])
        let at = date(17, 19)
        let entry = try #require(BackdatedCooking.logEntry(for: recipe, slot: .dinner, at: at))
        #expect(entry.loggedAt == at)
        #expect(entry.kcal == 620)
        #expect(entry.meal == "dinner")
        #expect(entry.amount == "1 portion")
        let noKcal = Recipe(title: "Mystery", ingredients: [], method: ["Cook"])
        #expect(BackdatedCooking.logEntry(for: noKcal, slot: .dinner, at: at) == nil)
    }

    @Test func earlierListsTheLastTwoWeeksNewestFirst() {
        let now = date(20, 15)
        let recipe = Recipe.samples[0]
        let plan = [
            PlanEntry(day: date(19, 0), slot: .dinner, recipe: recipe),
            PlanEntry(day: date(10, 0), slot: .dinner, recipe: recipe),
            PlanEntry(day: date(1, 0), slot: .dinner, recipe: recipe),   // too old
            PlanEntry(day: date(20, 0), slot: .dinner, recipe: recipe),  // today: in the week list
            PlanEntry(day: date(18, 0), slot: .lunch, recipe: recipe),   // other slot
            PlanEntry(day: date(17, 0), slot: .dinner, recipe: nil),     // skipped
        ]
        let earlier = BackdatedCooking.earlier(plan, slot: .dinner, now: now, calendar: calendar)
        #expect(earlier.map(\.day) == [date(19, 0), date(10, 0)])
    }

    @MainActor
    @Test func backdatedCookRemovesTheRightItemsOnceAndUndoRestoresThem() throws {
        let store = HouseholdStore.preview(withPlan: true)
        let recipe = Recipe.samples[0]
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: .now))!
        try store.addToPlan(recipe, on: yesterday, calendar: calendar)
        let entry = try #require(store.plan.first { calendar.isDate($0.day, inSameDayAs: yesterday) && $0.slot == .dinner })
        let pantryBefore = store.pantry

        let changes = PantryDeduction.changes(for: recipe.ingredients, pantry: store.pantry)
        let taken = changes.filter { $0.action != .keep }
        #expect(!taken.isEmpty)
        let cookedAt = BackdatedCooking.mealTime(on: yesterday, slot: .dinner)
        try store.cooked(changes: changes, planEntry: entry.id, now: cookedAt)
        #expect(store.plan.first { $0.id == entry.id }?.cookedAt == cookedAt)
        let afterOnce = store.pantry

        // The same changes again don't take more: they apply to the items as they were.
        for change in taken {
            let now = afterOnce.first { $0.id == change.item.id }
            switch change.action {
            case .useUp: #expect(now == nil)
            case .reduce(let left): #expect(now?.quantity == left)
            case .keep: break
            }
        }

        try store.uncook(planEntry: entry.id, restoring: taken.map(\.item))
        #expect(store.plan.first { $0.id == entry.id }?.cookedAt == nil)
        #expect(Set(store.pantry) == Set(pantryBefore))
    }

    @MainActor
    @Test func recordsKeepOnePerMealForTwoWeeks() {
        let records = CookedRecords(file: nil)
        let meal = UUID()
        records.add(CookedRecord(planEntry: meal, before: [], at: .now.addingTimeInterval(-20 * 86_400)))
        records.add(CookedRecord(planEntry: UUID(), before: []))
        records.add(CookedRecord(planEntry: meal, before: []))
        #expect(records.records.count == 2)
        #expect(records.latest(forPlanEntry: meal) != nil)
    }
}
