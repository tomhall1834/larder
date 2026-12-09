import SwiftData
import SwiftUI

/// The last 7 days against the calorie target, on the Week tab (Tommy, 09/12): a bar for each day,
/// with the target as a line. Blue up to the target, and striped ink for anything above it, so the
/// two differ by pattern as well as colour: never red, never a warning (guardrails, rule 4).
/// Tapping a day opens it on Today.
struct TargetDaysCard: View {
    @Query(sort: \GoalRecord.createdAt) private var goals: [GoalRecord]
    @Query private var entries: [FoodLogEntry]
    @Environment(TodayNavigation.self) private var navigation
    @Environment(\.openTab) private var openTab
    @Environment(\.dynamicTypeSize) private var typeSize
    private let dates: [Date]
    private let today: Date

    init(today: Date = .now) {
        let dates = TargetDays.days(before: today)
        self.dates = dates
        self.today = today
        let start = dates.first ?? today, end = Calendar.current.startOfDay(for: today)
        _entries = Query(filter: #Predicate<FoodLogEntry> { $0.loggedAt >= start && $0.loggedAt < end })
    }

    private var days: [TargetDays.Day] {
        TargetDays.summary(entries: entries, days: dates) { date in
            TargetDays.goal(on: date, goals: goals, createdAt: \.createdAt)
                .map { CalorieTarget.today($0.todayGoal, activeKcal: nil).kcal }
        }
    }

    var body: some View {
        let days = days
        if !goals.isEmpty, !days.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("LAST 7 DAYS")
                        .font(.dm(.caption).weight(.semibold))
                        .tracking(0.5)
                        .foregroundStyle(.muted)
                    Text(TargetDays.line(days))
                        .font(.dm(.subheadline).weight(.semibold))
                        .foregroundStyle(.ink)
                }
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(days) { day in column(day) }
                }
                legend
            }
            .padding(14)
            .styleCCard(padding: 0)
        }
    }

    private func column(_ day: TargetDays.Day) -> some View {
        Button {
            navigation.daysBack = FoodLogDay.daysBack(from: day.date, to: today)
            openTab("today")
        } label: {
            VStack(spacing: 6) {
                bar(day)
                    .frame(height: 64)
                Text(day.date.formatted(.dateTime.weekday(.narrow).locale(Locale(identifier: "en_GB"))))
                    .font(.dm(.caption).weight(.semibold))
                    .foregroundStyle(.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(spoken(day))
        .accessibilityHint("Opens this day on Today")
    }

    /// Full height is 1.25 × the target, so a day above shows above the line.
    private func bar(_ day: TargetDays.Day) -> some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let targetY = height / 1.25
            ZStack(alignment: .bottom) {
                if day.result == .notLogged {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .frame(height: targetY)
                } else {
                    let eatenY = targetY * Double(day.eaten) / Double(max(day.target, 1))
                    VStack(spacing: 0) {
                        if day.result == .above {
                            Stripes()
                                .frame(height: max(3, min(height, eatenY) - targetY))
                        }
                        Color.info
                            .frame(height: max(4, min(eatenY, targetY)))
                    }
                    .clipShape(.rect(cornerRadius: 4))
                }
                // The target.
                Rectangle()
                    .fill(Color.linestrong)
                    .frame(height: 1.5)
                    .offset(y: -targetY)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }

    private var legend: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { legendItems }
            VStack(alignment: .leading, spacing: 4) { legendItems }
        }
        .font(.dm(.caption))
        .foregroundStyle(.muted)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var legendItems: some View {
        key(AnyView(Color.info), "Within target")
        key(AnyView(Stripes()), "Above")
        Text("Line: target · tap a day to see it")
    }

    private func key(_ swatch: AnyView, _ text: String) -> some View {
        HStack(spacing: 5) {
            swatch.frame(width: 12, height: 12).clipShape(.rect(cornerRadius: 2))
            Text(text)
        }
    }

    private func spoken(_ day: TargetDays.Day) -> String {
        let date = day.date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "en_GB")))
        switch day.result {
        case .notLogged: return "\(date): nothing logged"
        case .within: return "\(date): \(day.eaten) of \(day.target) kilocalories, within target"
        case .above: return "\(date): \(day.eaten) kilocalories, \(day.eaten - day.target) above the \(day.target) target"
        }
    }
}

/// Diagonal ink stripes for the part of a day above its target.
private struct Stripes: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            var x = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 5
            }
            context.stroke(path, with: .color(.ink), lineWidth: 1.5)
        }
        .background(Color.seg)
    }
}

#Preview("Last 7 days · light") {
    ScrollView { TargetDaysCard().padding(20) }
        .background(Color.bg)
        .environment(TodayNavigation())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Last 7 days · dark") {
    ScrollView { TargetDaysCard().padding(20) }
        .background(Color.bg)
        .environment(TodayNavigation())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}
