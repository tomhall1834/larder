import Foundation
import SwiftData
import SwiftUI
import WidgetKit

/// Writes today's plan and calories for the iPhone widgets (Tommy, 10/12) and asks them to reload
/// when it changed. Run when the app comes and goes, after logging, and after Ate as planned.
/// Does nothing on builds without the App Group (see `TodaySnapshot`).
@MainActor
enum TodayWidgetFeed {
    static func refresh(context: ModelContext, plan: [PlanEntry], now: Date = .now) {
        guard let defaults = TodaySnapshot.shared else { return }
        let range = FoodLogDay.range(for: now)
        let start = range.lowerBound, end = range.upperBound
        let logged = (try? context.fetch(FetchDescriptor<FoodLogEntry>(
            predicate: #Predicate { $0.loggedAt >= start && $0.loggedAt < end }))) ?? []
        var goals = FetchDescriptor<GoalRecord>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        goals.fetchLimit = 1
        let target = (try? context.fetch(goals))?.first?.dailyTargetKcal
        let snapshot = make(plan: plan, loggedMeals: logged.map(\.meal), eatenKcal: logged.reduce(0) { $0 + $1.kcal },
                            targetKcal: target, times: .load(), now: now)
        if snapshot.save(to: defaults) {
            for kind in TodaySnapshot.widgetKinds { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
        }
    }

    /// Pure, for tests.
    static func make(plan: [PlanEntry], loggedMeals: [String], eatenKcal: Int, targetKcal: Int?,
                     times: DayTimes, now: Date, calendar: Calendar = .current) -> TodaySnapshot {
        let today = calendar.startOfDay(for: now)
        let meals = MealSlot.allCases.map { slot in
            let entry = PlanMoves.entry(plan, day: today, slot: slot, calendar: calendar)
            let recipe = entry?.recipe
            return TodaySnapshot.Meal(
                slot: slot.rawValue, title: recipe?.title, kcal: recipe?.kcalPerServing,
                time: DayTimes.date(times.minutes(for: slot), on: today, calendar: calendar),
                entryID: recipe == nil ? nil : entry?.id.uuidString,
                logged: loggedMeals.contains(slot.rawValue) || entry?.cookedAt != nil)
        }
        return TodaySnapshot(day: today, meals: meals, targetKcal: targetKcal, eatenKcal: eatenKcal)
    }
}

/// Keeps the widgets in step while the app is open: whenever today's log or the plan changes.
struct TodayWidgetUpdater: ViewModifier {
    @Environment(HouseholdStore.self) private var store
    @Environment(\.modelContext) private var context
    @Query private var logged: [FoodLogEntry]
    @Query private var goals: [GoalRecord]

    init() {
        let start = Calendar.current.date(byAdding: .day, value: -1, to: .now) ?? .now
        _logged = Query(filter: #Predicate<FoodLogEntry> { $0.loggedAt >= start })
    }

    func body(content: Content) -> some View {
        content.onChange(of: fingerprint, initial: true) {
            TodayWidgetFeed.refresh(context: context, plan: store.plan)
        }
    }

    private var fingerprint: [String] {
        logged.map { "\($0.meal)\($0.kcal)" } + goals.map { "\($0.dailyTargetKcal)" }
            + store.plan.map { "\($0.id)\($0.recipe?.title ?? "")\($0.cookedAt != nil)" }
    }
}
