import Charts
import SwiftData
import SwiftUI

/// Progress, as in the design: 8 weeks of weekly averages (weight, calories, activity), the
/// numbers underneath, and the two-week check-in (guardrails, rule 3). Unfolded, the chart and
/// the numbers sit side by side.
struct ProgressScreen: View {
    enum Tab: String, CaseIterable, Identifiable {
        case weight = "Weight", calories = "Calories", activity = "Activity"
        var id: Self { self }
    }

    @Environment(HealthModel.self) private var health
    @Environment(\.modelContext) private var context
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Query(sort: \GoalRecord.createdAt, order: .reverse) private var goals: [GoalRecord]
    @Query(sort: \FitnessPlanRecord.createdAt, order: .reverse) private var plans: [FitnessPlanRecord]
    @Query private var marks: [SessionMark]
    @Query private var changes: [SessionChange]
    @Query private var entries: [FoodLogEntry]
    @SceneStorage("progress.tab") private var tab: Tab = .weight

    init(now: Date = .now) {
        let start = Calendar.current.date(byAdding: .day, value: -63, to: now) ?? now
        _entries = Query(filter: #Predicate<FoodLogEntry> { $0.loggedAt >= start })
    }

    private var goal: GoalRecord? { goals.first }
    private var weeks: [WeekAverage] { WeightTrend.weeklyAverages(health.snapshot.weights) }
    private var intake: [(date: Date, kcal: Int)] { entries.map { ($0.loggedAt, $0.kcal) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Last 8 weeks")
                    .font(.subheadline)
                    .foregroundStyle(.muted)
                Picker("Show", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if sizeClass == .regular {
                    HStack(alignment: .top, spacing: 16) {
                        chartCard.frame(maxWidth: .infinity)
                        VStack(spacing: 12) { stats; checkIn }.frame(maxWidth: .infinity)
                    }
                } else {
                    chartCard
                    stats
                    checkIn
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .background(Color.bg)
        .navigationTitle("Progress")
        .toolbarTitleDisplayMode(.inlineLarge)
        .refreshable { await health.refresh() }
    }

    // MARK: Chart

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch tab {
            case .weight: weightChart
            case .calories: caloriesChart
            case .activity: activityChart
            }
        }
        .padding(14)
        .background(Color.surface, in: .rect(cornerRadius: 18))
    }

    @ViewBuilder
    private var weightChart: some View {
        let known = weeks.compactMap { week in week.kg.map { (week.weekStart, $0) } }
        if let first = known.first, let last = known.last, known.count >= 2 {
            let change = ((last.1 - first.1) * 10).rounded() / 10
            let rate = WeightTrend.lossPerWeek(weeks)
            let planned = goal.map { Recalibration.plannedKgPerWeek(targetKcal: $0.dailyTargetKcal, maintenanceKcal: $0.maintenanceKcal) } ?? 0
            HStack(alignment: .firstTextBaseline) {
                Text("\(change > 0 ? "+" : change < 0 ? "−" : "")\(abs(change).formatted()) kg")
                    .font(.system(.title, design: .rounded, weight: .heavy))
                    .foregroundStyle(.ink)
                Spacer()
                if let rate {
                    let onTrack = goal != nil && abs(rate - planned) <= Recalibration.tolerance
                    Text(onTrack ? "On track · \(kg(rate)) kg a week" : rate >= 0 ? "\(kg(rate)) kg a week" : "+\(kg(-rate)) kg a week")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(onTrack ? Color.accenttext : Color.muted)
                }
            }
            Chart {
                ForEach(known, id: \.0) { week, kg in
                    LineMark(x: .value("Week", week, unit: .weekOfYear), y: .value("kg", kg), series: .value("Line", "Average"))
                        .foregroundStyle(Color.accent)
                        .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
                if let last = known.last {
                    PointMark(x: .value("Week", last.0, unit: .weekOfYear), y: .value("kg", last.1))
                        .foregroundStyle(Color.accent)
                        .symbolSize(80)
                }
                if goal != nil, planned > 0 {
                    ForEach([first, (weeks.last?.weekStart ?? last.0, first.1)], id: \.0) { week, _ in
                        let weeksIn = Double(Calendar.current.dateComponents([.day], from: first.0, to: week).day ?? 0) / 7
                        LineMark(x: .value("Week", week, unit: .weekOfYear), y: .value("kg", first.1 - planned * weeksIn),
                                 series: .value("Line", "Plan"))
                            .foregroundStyle(Color.linestrong)
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 5]))
                    }
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis { AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .frame(height: 170)
            .accessibilityLabel("Weekly average weight over 8 weeks")
            .accessibilityValue("\(first.1.formatted()) kg to \(last.1.formatted()) kg")
            Text("Uses weekly averages, so day-to-day swings from water and salt don't throw you off. The dashed line is the plan.")
                .font(.caption)
                .foregroundStyle(.muted)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            empty("Weigh in a few times a week with any scale that saves to Apple Health. Weekly averages show here after two weeks.")
        }
    }

    @ViewBuilder
    private var caloriesChart: some View {
        let weekly = ProgressStats.weeklyIntake(intake).compactMap { week in week.kcal.map { (week.weekStart, $0) } }
        if weekly.isEmpty {
            empty("Log food for a week and your average intake shows here.")
        } else {
            let average = weekly.map(\.1).reduce(0, +) / weekly.count
            HStack(alignment: .firstTextBaseline) {
                Text("\(average.formatted()) kcal")
                    .font(.system(.title, design: .rounded, weight: .heavy))
                    .foregroundStyle(.ink)
                Spacer()
                if let goal {
                    Text("Target \(goal.dailyTargetKcal.formatted())")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.muted)
                }
            }
            Chart {
                ForEach(weekly, id: \.0) { week, kcal in
                    BarMark(x: .value("Week", week, unit: .weekOfYear), y: .value("kcal", kcal))
                        .foregroundStyle(Color.accent)
                        .cornerRadius(4)
                }
                if let goal {
                    RuleMark(y: .value("Target", goal.dailyTargetKcal))
                        .foregroundStyle(Color.linestrong)
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 5]))
                }
            }
            .chartXAxis { AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .frame(height: 170)
            .accessibilityLabel("Average daily intake each week, on days you logged")
            Text("Average on the days you logged. Days without a log are left out, not counted as zero.")
                .font(.caption)
                .foregroundStyle(.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var activityChart: some View {
        let weekly = ProgressStats.weeklyActive(health.snapshot.dailyActive).compactMap { week in week.kcal.map { (week.weekStart, $0) } }
        if weekly.isEmpty {
            empty("Wear your Apple Watch and active calories show here.")
        } else {
            let average = weekly.map(\.1).reduce(0, +) / weekly.count
            Text("\(average.formatted()) kcal a day")
                .font(.system(.title, design: .rounded, weight: .heavy))
                .foregroundStyle(.ink)
            Chart {
                ForEach(weekly, id: \.0) { week, kcal in
                    BarMark(x: .value("Week", week, unit: .weekOfYear), y: .value("kcal", kcal))
                        .foregroundStyle(Color.accent)
                        .cornerRadius(4)
                }
            }
            .chartXAxis { AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .frame(height: 170)
            .accessibilityLabel("Average active calories a day, each week")
            Text("Active calories from your Apple Watch. They're for information: your target already includes your usual activity.")
                .font(.caption)
                .foregroundStyle(.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.muted)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Stats

    private var stats: some View {
        let now = Date.now
        let start = Calendar.current.date(byAdding: .day, value: -55, to: now) ?? now
        let days = ProgressStats.daysLogged(entries.map(\.loggedAt), from: start, to: now)
        let vsTarget = goal.flatMap { ProgressStats.intakeVsTarget(intake.filter { $0.date >= start }, targetKcal: $0.dailyTargetKcal) }
        let plan = plans.first
        let workouts = ProgressStats.workoutsDone(planStart: max(plan?.startDate ?? now, start),
                                                  setup: TrainingSetup(plans: plans, changes: changes),
                                                  workouts: health.snapshot.workouts, marked: Set(marks.map(\.day)))
        let active = health.snapshot.dailyActive.filter { $0.date >= start && $0.value > 0 }.map(\.value)
        return VStack(spacing: 0) {
            statRow("Days logged", "\(days.logged) of \(days.of)")
            Divider().overlay(Color.linesoft)
            statRow("Average intake vs target", vsTarget.map { $0 == 0 ? "On target" : "\($0 > 0 ? "+" : "−")\(abs($0))%" } ?? "–")
            Divider().overlay(Color.linesoft)
            statRow("Workouts completed", workouts.of > 0 ? "\(workouts.done) of \(workouts.of)" : "–")
            Divider().overlay(Color.linesoft)
            statRow("Average active kcal", active.isEmpty ? "–" : "\(Int((active.reduce(0, +) / Double(active.count)).rounded())) a day")
        }
        .padding(.horizontal, 14)
        .background(Color.surface, in: .rect(cornerRadius: 14))
    }

    private func statRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.subheadline).foregroundStyle(.ink)
            Spacer()
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(.ink)
        }
        .frame(minHeight: 46)
        .accessibilityElement(children: .combine)
    }

    // MARK: Check-in

    @ViewBuilder
    private var checkIn: some View {
        if let goal {
            if goal.reviewAt <= .now {
                let review = Recalibration.review(targetKcal: goal.dailyTargetKcal, maintenanceKcal: goal.maintenanceKcal,
                                                  sex: goal.sex, weeks: weeks)
                VStack(alignment: .leading, spacing: 10) {
                    Text(review.message)
                        .font(.subheadline)
                        .foregroundStyle(.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        // Says what the card is before the suggestion, as the buttons follow it.
                        .accessibilityLabel("Two-week check-in. \(review.message)")
                        .accessibilityAddTraits(.isHeader)
                    AdaptiveStack(spacing: 10) {
                        if review.isChange {
                            Button("Use \(review.suggestedKcal.formatted()) kcal") { apply(review.suggestedKcal, to: goal) }
                                .buttonStyle(.borderedProminent)
                            Button("Keep \(goal.dailyTargetKcal.formatted())") { postpone(goal) }
                                .buttonStyle(.bordered)
                        } else {
                            Button("OK") { postpone(goal) }
                                .buttonStyle(.bordered)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .controlSize(.large)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.infotint, in: .rect(cornerRadius: 12))
            } else {
                Text("Next two-week check-in: \(goal.reviewAt.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "en_GB")))). Your target is \(goal.dailyTargetKcal.formatted()) kcal.")
                    .font(.subheadline)
                    .foregroundStyle(.ink2)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.infotint, in: .rect(cornerRadius: 12))
            }
        }
    }

    private func apply(_ kcal: Int, to goal: GoalRecord) {
        context.insert(goal.recalibrated(to: kcal))
        try? context.save()
    }

    private func postpone(_ goal: GoalRecord) {
        goal.reviewAt = Calendar.current.date(byAdding: .day, value: Recalibration.reviewDays, to: .now) ?? .now
        try? context.save()
    }

    private func kg(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }
}

#Preview("Progress · light") {
    NavigationStack { ProgressScreen() }
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Progress · dark") {
    NavigationStack { ProgressScreen() }
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}

#Preview("Progress · empty") {
    NavigationStack { ProgressScreen() }
        .environment(HealthModel.preview(HealthSnapshot()))
        .modelContainer(PrivateStore.preview(withGoal: false, withLogs: false, withTraining: false))
}

#Preview("Progress · check-in due · dark") {
    let container = PrivateStore.preview()
    if let goal = try? container.mainContext.fetch(FetchDescriptor<GoalRecord>()).first {
        goal.reviewAt = .now.addingTimeInterval(-86_400)
    }
    return NavigationStack { ProgressScreen() }
        .environment(HealthModel.preview())
        .modelContainer(container)
        .preferredColorScheme(.dark)
}
