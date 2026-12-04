import Foundation
import Testing
@testable import Larder

/// LARD-80: moving meals by day and slot, the "Not cooked?" banner, and use-by warnings.
@MainActor
@Suite struct PlanMovesTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 9))! }
    var days: [Date] { WeekPlan.days(from: now, calendar: calendar) }
    func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))! }

    func meal(_ offset: Int, _ title: String, slot: MealSlot = .dinner, cooked: Bool = false,
              ingredients: [Ingredient] = []) -> PlanEntry {
        PlanEntry(day: day(offset), slot: slot, recipe: Recipe(title: title, ingredients: ingredients, method: []),
                  cookedAt: cooked ? day(offset) : nil)
    }

    // MARK: Move and swap

    @Test func moveToAnEmptySlotMovesOnlyThatMeal() throws {
        let pie = meal(0, "Pie")
        let moves = try #require(PlanMoves.moveTo(pie, day: day(2), slot: .lunch, entries: [pie], now: now, calendar: calendar))
        #expect(moves == [PlanMove(id: pie.id, day: day(2), slot: .lunch)])
    }

    @Test func moveOntoATakenSlotSwaps() throws {
        let pie = meal(0, "Pie")
        let soup = meal(3, "Soup", slot: .lunch)
        let moves = try #require(PlanMoves.moveTo(pie, day: day(3), slot: .lunch, entries: [pie, soup], now: now, calendar: calendar))
        #expect(moves == [PlanMove(id: pie.id, day: day(3), slot: .lunch),
                          PlanMove(id: soup.id, day: day(0), slot: .dinner)])
    }

    @Test func movingToWhereItIsDoesNothing() {
        let pie = meal(1, "Pie")
        #expect(PlanMoves.moveTo(pie, day: day(1), slot: .dinner, entries: [pie], now: now, calendar: calendar) == [])
    }

    @Test func storeAppliesDayAndSlot() throws {
        let store = HouseholdStore(kind: .inMemory)
        try store.addToPlan(Recipe.samples[0], on: days[0])
        try store.addToPlan(Recipe.samples[1], on: days[2], slot: .lunch)
        let first = try #require(store.plan.first { $0.slot == .dinner })
        let moves = try #require(PlanMoves.moveTo(first, day: days[2], slot: .lunch, entries: store.plan,
                                                  now: now, calendar: calendar))
        try store.moveEntries(moves)
        #expect(PlanMoves.entry(store.plan, day: days[2], slot: .lunch)?.recipe?.title == Recipe.samples[0].title)
        #expect(PlanMoves.entry(store.plan, day: days[0], slot: .dinner)?.recipe?.title == Recipe.samples[1].title)
    }

    // MARK: Not cooked?

    @Test func missedMealsAreRecentUncookedPastMealsOldestFirst() {
        let plan = [meal(-1, "Yesterday's curry"),
                    meal(-2, "Cooked pie", cooked: true),
                    meal(-2, "Porridge", slot: .breakfast),
                    meal(-5, "Too long ago"),
                    meal(0, "Tonight"),
                    PlanEntry(day: day(-1), slot: .lunch, recipe: nil, note: "Out / takeaway")]
        #expect(PlanMoves.missed(plan, now: now, calendar: calendar).map { $0.recipe?.title } == ["Porridge", "Yesterday's curry"])
    }

    @Test func movingAMissedMealToTodayPushesTodaysMealForwardNotBack() throws {
        let curry = meal(-1, "Curry")
        let tonight = meal(0, "Tonight's pie")
        let tomorrow = meal(1, "Tomorrow's soup")
        let moves = try #require(PlanMoves.moveTo(curry, day: now, slot: .dinner, entries: [curry, tonight, tomorrow],
                                                  now: now, calendar: calendar))
        #expect(moves == [PlanMove(id: curry.id, day: day(0), slot: .dinner),
                          PlanMove(id: tonight.id, day: day(2), slot: .dinner)])
    }

    @Test func movingAMissedMealIntoAFullWeekIsRefused() {
        let curry = meal(-1, "Curry")
        let week = (0..<7).map { meal($0, "Meal \($0)") }
        #expect(PlanMoves.moveTo(curry, day: now, slot: .dinner, entries: [curry] + week, now: now, calendar: calendar) == nil)
    }

    @Test func skippingAMissedMealTakesItOffTheBanner() throws {
        let store = HouseholdStore(kind: .inMemory)
        let yesterday = try #require(Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: .now)))
        try store.addToPlan(Recipe.samples[0], on: yesterday)
        let missed = try #require(PlanMoves.missed(store.plan).first)
        try store.skipMissed(missed)
        #expect(PlanMoves.missed(store.plan).isEmpty)
        #expect(store.plan.first?.note == "Not cooked")
    }

    // MARK: Shopping list and use-by

    @Test func movingAMissedMealToTodayPutsItsShoppingBack() throws {
        let store = HouseholdStore(kind: .inMemory)
        let yesterday = try #require(Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: .now)))
        let recipe = Recipe(title: "Lamb tagine", minutes: 60, servings: 2,
                            ingredients: [Ingredient(name: "Lamb shoulder", quantity: 500, unit: "g")], method: ["Cook."])
        try store.addToPlan(recipe, on: yesterday)
        _ = try store.updateShoppingFromPlan()
        #expect(!store.shopping.contains { $0.name.localizedCaseInsensitiveContains("lamb") })

        let missed = try #require(PlanMoves.missed(store.plan).first)
        try store.moveEntries(try #require(PlanMoves.moveTo(missed, day: .now, slot: .dinner, entries: store.plan)))
        #expect(store.shopping.contains { $0.name.localizedCaseInsensitiveContains("lamb") })
    }

    @Test func warnsWhenSomethingFreshGoesOffBeforeTheNewDay() {
        let chicken = PantryItem(name: "Chicken thighs", location: .fridge, quantity: 6, useBy: day(1))
        let rice = PantryItem(name: "Rice", location: .cupboard, quantity: 1, unit: .kg)
        let curry = meal(0, "Chicken curry", ingredients: [Ingredient(name: "Chicken thighs", quantity: 4, unit: "count"),
                                                         Ingredient(name: "Rice", quantity: 200, unit: "g")])
        let later = PlanMoves.useByWarnings([PlanMove(id: curry.id, day: day(3), slot: .dinner)],
                                            entries: [curry], pantry: [chicken, rice], calendar: calendar)
        #expect(later.map(\.item) == ["Chicken thighs"])
        #expect(UseByWarning.summary(later).first?.hasPrefix("Chicken curry on") == true)

        // Already past on the old day: the move didn't cause it, so no warning.
        let old = PantryItem(name: "Chicken thighs", location: .fridge, quantity: 6, useBy: day(-1))
        #expect(PlanMoves.useByWarnings([PlanMove(id: curry.id, day: day(3), slot: .dinner)],
                                        entries: [curry], pantry: [old, rice], calendar: calendar).isEmpty)

        // On or before its use-by day is fine.
        #expect(PlanMoves.useByWarnings([PlanMove(id: curry.id, day: day(1), slot: .lunch)],
                                        entries: [curry], pantry: [chicken, rice], calendar: calendar).isEmpty)
    }
}
