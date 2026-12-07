import Foundation
import SwiftData
import Testing
@testable import Larder

/// Tommy's notes of 07/12: use larder items (LARD-100), clear the week (LARD-99), several sessions a
/// day (LARD-101).
@MainActor
@Suite struct WeekFeedbackTests {
    private let calendar = TrainingPlanner.calendar
    private var monday: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 7))! }

    private let breast = PantryItem(name: "Chicken breast", location: .fridge, quantity: 2)
    private let leeks = PantryItem(name: "Leeks", location: .fridge, quantity: 3)
    private var traybake: Recipe {
        Recipe(title: "Chicken traybake", servings: 2,
               ingredients: [Ingredient(name: "Chicken thighs", quantity: 4, unit: "count"),
                             Ingredient(name: "Leeks", quantity: 2, unit: "count")], method: ["Roast."])
    }

    // MARK: Use from the larder

    @Test func chickenBreastCanStandInForThighs() {
        let pantry = [breast, leeks, PantryItem(name: "Red peppers", location: .fridge)]
        #expect(GotIt.similar("chicken thighs", in: pantry).map(\.name) == ["Chicken breast"])
        #expect(GotIt.similar("red onion", in: pantry).isEmpty) // "red" alone isn't enough
        let changed = GotIt.substitute("chicken thighs", with: breast, in: traybake)
        #expect(changed.ingredients[0].name == "Chicken breast" && changed.ingredients[0].pantryID == breast.id)
        #expect(StockPlanner.cover(changed, servings: 2, ledger: pantry).buy.contains("chicken breast"))  // 2 in, 4 needed
        #expect(WeekDrafter.stockLine(changed, ledger: pantry).buy.isEmpty)
        // A short idea stops listing it to buy.
        let idea = Recipe(title: "Chicken wraps", ingredients: [], method: [], usesPantryIDs: [], toBuy: ["chicken thighs", "wraps"])
        let swapped = GotIt.substitute("chicken thighs", with: breast, in: idea)
        #expect(swapped.toBuy == ["wraps"] && swapped.usesPantryIDs == [breast.id])
    }

    @Test func pickingFromTheLarder() {
        let pantry = [breast, leeks]
        #expect(LarderPick.names(pantry + [PantryItem(name: "leeks", location: .cupboard)]).count == 2)
        #expect(LarderPick.uses(traybake, all: ["Leeks"], pantry: pantry))
        #expect(!LarderPick.uses(traybake, all: ["Leeks", "Chicken breast"], pantry: pantry))
        #expect(LarderPick.wish(["Chicken breast", "Leeks"]) == "A meal that uses chicken breast and leeks from my kitchen")
    }

    // MARK: Clear the week

    @Test func clearingLeavesCookedMealsAndOtherWeeks() throws {
        let store = HouseholdStore(kind: .inMemory)
        let days = WeekPlan.days()
        try store.addToPlan(traybake, on: days[0])
        try store.addToPlan(traybake, on: days[1], slot: .lunch)
        try store.skip(day: days[2])
        let later = Calendar.current.date(byAdding: .day, value: 9, to: days[0])!
        try store.addToPlan(traybake, on: later)
        let cooked = PlanEntry(day: days[3], recipe: traybake, cookedAt: .now)
        let clearable = WeekPlan.clearable(store.plan + [cooked], days: days)
        #expect(clearable.count == 3)
        try store.removePlanEntries(clearable.map(\.id))
        #expect(store.plan.count == 1)
        try store.restorePlanEntries(clearable)
        #expect(store.plan.count == 4)
        #expect(store.plan.contains { $0.recipe == nil && Calendar.current.isDate($0.day, inSameDayAs: days[2]) })
    }

    // MARK: Several sessions a day

    @Test func addedSessionsCountTheirOwnWorkouts() {
        let main = PlannedDay(date: monday, kind: .strengthA)
        let run = ExtraPlan(id: UUID(), day: monday, kind: .walk, custom: nil, addedAt: monday, doneAt: nil)
        let squash = ExtraPlan(id: UUID(), day: monday, kind: .hiit, custom: nil, addedAt: monday.addingTimeInterval(1), doneAt: nil)
        let at = { (hour: Double) in monday.addingTimeInterval(hour * 3600) }
        // Only the weights were recorded: nothing added is done.
        let weights = [WorkoutRecord(start: at(7), minutes: 40, activity: .strength)]
        #expect(ExtraPlan.done([run, squash], main: main, workouts: weights, marked: []).isEmpty)
        // A run as well: the run is done.
        let both = weights + [WorkoutRecord(start: at(18), minutes: 30, activity: .run)]
        #expect(ExtraPlan.done([run, squash], main: main, workouts: both, marked: []) == [run.id])
        // Two strength sessions in Health, a strength day and weights added: both count.
        let gym = ExtraPlan(id: UUID(), day: monday, kind: .strengthB, custom: nil, addedAt: monday, doneAt: nil)
        let twice = weights + [WorkoutRecord(start: at(19), minutes: 30, activity: .strength)]
        #expect(ExtraPlan.done([gym], main: main, workouts: twice, marked: []) == [gym.id])
        #expect(ExtraPlan.done([gym], main: main, workouts: weights, marked: []).isEmpty)
        // Ticked by hand.
        var ticked = squash
        ticked.doneAt = .now
        #expect(ExtraPlan.done([ticked], main: main, workouts: [], marked: []) == [squash.id])
    }

    @Test func addedSessionsAreSavedPrivately() throws {
        let container = PrivateStore.makeContainer(inMemory: true)
        let context = container.mainContext
        TrainingRecords.saveExtra(.walk, custom: nil, on: monday, replacing: nil, context: context)
        let saved = try context.fetch(FetchDescriptor<ExtraSession>())
        #expect(saved.count == 1 && saved[0].plan.kind == .walk)
        TrainingRecords.setExtraDone(true, extra: saved[0], context: context)
        #expect(saved[0].doneAt != nil)
        TrainingRecords.saveExtra(.hiit, custom: nil, on: monday, replacing: saved[0], context: context)
        #expect(saved[0].plan.kind == .hiit && saved[0].doneAt == nil)
        TrainingRecords.removeExtra(saved[0], context: context)
        #expect(try context.fetch(FetchDescriptor<ExtraSession>()).isEmpty)
    }
}
