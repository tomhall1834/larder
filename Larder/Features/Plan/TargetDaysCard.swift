import SwiftData
import SwiftUI

/// The last 7 days on the Week tab (Tommy, 09/12; redrawn 14/12 to match the day's chart, mockup
/// docs/mockups/energy-balance-chart.html): a bar of what was eaten each day, against the same
/// maintain line, target line and exercise strip as a day, set at the days' averages. Blue up to the
/// target and striped above it: never red, never a warning (guardrails, rule 4). Today is paler
/// until it's over and isn't counted. Tapping a day opens it on Today.
struct TargetDaysCard: View {
    @Query(sort: \GoalRecord.createdAt) private var goals: [GoalRecord]
    @Query private var entries: [FoodLogEntry]
    @Environment(TodayNavigation.self) private var navigation
    @Environment(HealthModel.self) private var health
    @Environment(\.openTab) private var openTab
    private let dates: [Date]
    private let today: Date

    init(today: Date = .now) {
        let start = Calendar.current.startOfDay(for: today)
        let dates = (0...6).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: start) }
        self.dates = dates
        self.today = today
        let first = dates.first ?? start, end = FoodLogDay.range(for: today).upperBound
        _entries = Query(filter: #Predicate<FoodLogEntry> { $0.loggedAt >= first && $0.loggedAt < end })
    }

    private var week: EnergyWeek {
        let calendar = Calendar.current
        return EnergyWeek(days: dates.compactMap { date in
            guard let goal = TargetDays.goal(on: date, goals: goals, createdAt: \.createdAt) else { return nil }
            let isToday = calendar.isDate(date, inSameDayAs: today)
            let active = isToday ? health.snapshot.todayActiveKcal
                : health.snapshot.dailyActive.first { calendar.isDate($0.date, inSameDayAs: date) }?.value
            let logged = FoodLogDay.entries(entries, on: date)
            let target = CalorieTarget.today(goal.todayGoal, activeKcal: active)
            let balance = EnergyBalance(goal: goal.todayGoal, target: target, eaten: logged.reduce(0) { $0 + $1.kcal })
            return EnergyDay(date: date, balance: balance, logged: !logged.isEmpty, isToday: isToday)
        })
    }

    var body: some View {
        let week = week
        if !goals.isEmpty, !week.days.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("LAST 7 DAYS")
                        .font(.dm(.caption).weight(.semibold))
                        .tracking(0.5)
                        .foregroundStyle(.muted)
                    Text(week.headline)
                        .font(.dm(.subheadline).weight(.semibold))
                        .foregroundStyle(.ink)
                    if let sub = week.subline {
                        Text(sub)
                            .font(.dm(.caption))
                            .foregroundStyle(.muted)
                    }
                }
                EnergyBars(bars: week.days.map { day in
                    EnergyBar(day: day, label: label(day)) {
                        navigation.daysBack = FoodLogDay.daysBack(from: day.date, to: today)
                        openTab("today")
                    }
                }, maintain: week.maintain, target: week.target, noExerciseTarget: week.noExerciseTarget)
                .frame(height: 170)
                EnergyLegend(maintain: week.maintain, target: week.target,
                             showsExercise: (week.noExerciseTarget ?? week.target) < week.target)
                Text("Lines are your daily averages. Tap a day to see its own chart.")
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
            }
            .padding(14)
            .styleCCard(padding: 0)
        }
    }

    private func label(_ day: EnergyDay) -> String {
        day.isToday ? "Today" : day.date.formatted(.dateTime.weekday(.narrow).locale(Locale(identifier: "en_GB")))
    }
}

#Preview("Last 7 days · light") {
    ScrollView { TargetDaysCard().padding(20) }
        .background(Color.bg)
        .environment(TodayNavigation())
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Last 7 days · dark") {
    ScrollView { TargetDaysCard().padding(20) }
        .background(Color.bg)
        .environment(TodayNavigation())
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}
