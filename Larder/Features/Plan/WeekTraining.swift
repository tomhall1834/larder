import SwiftData
import SwiftUI

/// The training plan laid over any run of days (LARD-90), so the Week tab can show each day's
/// session under its meals even when the seven days cross a Monday. Pure, so it's tested.
struct TrainingSchedule: Equatable {
    var days: [PlannedDay]
    var workouts: [WorkoutRecord]
    var marked: Set<Date>
    var sessions: Int
    var planStart: Date

    init(dates: [Date], sessions: Int, planStart: Date, workouts: [WorkoutRecord], marked: Set<Date>,
         today: Date = .now, calendar: Calendar = TrainingPlanner.calendar) {
        self.workouts = workouts
        self.marked = marked
        self.sessions = sessions
        self.planStart = planStart
        var starts: [Date] = []
        for date in dates {
            let start = TrainingPlanner.weekStart(for: date, calendar: calendar)
            if !starts.contains(start) { starts.append(start) }
        }
        days = starts.flatMap { start in
            TrainingPlanner.adjusted(TrainingPlanner.week(containing: start, sessions: sessions, calendar: calendar),
                                     workouts: workouts, marked: marked, today: today, calendar: calendar)
        }
    }

    func day(on date: Date, calendar: Calendar = TrainingPlanner.calendar) -> PlannedDay? {
        days.first { calendar.isDate($0.date, inSameDayAs: date) }
    }

    func isDone(_ day: PlannedDay) -> Bool {
        TrainingPlanner.isDone(day, workouts: workouts, marked: marked)
    }

    func isMarked(_ day: PlannedDay) -> Bool {
        marked.contains(TrainingPlanner.calendar.startOfDay(for: day.date))
    }

    func state(for day: PlannedDay) -> DayState {
        DayState(day, week: days, workouts: workouts, marked: marked)
    }

    func weekNumber(on date: Date) -> Int {
        TrainingPlanner.weekNumber(planStart: planStart, on: date)
    }
}

/// Reads the private training records and Apple Health workouts, and hands the schedule for the
/// given days to its content. Training stays private to this phone (CLAUDE.md).
struct WithTraining<Content: View>: View {
    let dates: [Date]
    @ViewBuilder var content: (TrainingSchedule) -> Content

    @Environment(HealthModel.self) private var health
    @Query(sort: \FitnessPlanRecord.createdAt, order: .reverse) private var plans: [FitnessPlanRecord]
    @Query private var marks: [SessionMark]

    var body: some View {
        content(TrainingSchedule(dates: dates,
                                 sessions: plans.first?.sessionsPerWeek ?? TrainingPlanner.defaultSessions,
                                 planStart: plans.first?.startDate ?? .now,
                                 workouts: health.snapshot.workouts,
                                 marked: Set(marks.map(\.day))))
    }
}

/// Changes to the private training records.
@MainActor
enum TrainingRecords {
    static func setSessions(_ value: Int, restart: Bool, current: FitnessPlanRecord?, context: ModelContext) {
        let start = restart ? Date.now : (current?.startDate ?? .now)
        context.insert(FitnessPlanRecord(startDate: start, sessionsPerWeek: value))
        try? context.save()
    }

    static func setMarked(_ on: Bool, day: PlannedDay, context: ModelContext) {
        let start = TrainingPlanner.calendar.startOfDay(for: day.date)
        if on {
            context.insert(SessionMark(day: start, kind: day.kind))
        } else {
            let marks = (try? context.fetch(FetchDescriptor<SessionMark>())) ?? []
            for mark in marks where mark.day == start { context.delete(mark) }
        }
        try? context.save()
    }

    /// Makes the first plan record, so week 1 starts now.
    static func ensurePlan(context: ModelContext) {
        let count = (try? context.fetchCount(FetchDescriptor<FitnessPlanRecord>())) ?? 0
        guard count == 0 else { return }
        context.insert(FitnessPlanRecord())
        try? context.save()
    }
}

/// One day's session, opened from the Week or Today tab.
struct TrainingDayScreen: View {
    let date: Date

    @Environment(\.modelContext) private var context

    var body: some View {
        WithTraining(dates: [date]) { schedule in
            if let day = schedule.day(on: date) {
                WorkoutView(day: day, week: schedule.weekNumber(on: day.date),
                            isDone: schedule.isDone(day), isMarked: schedule.isMarked(day),
                            setMarked: { TrainingRecords.setMarked($0, day: day, context: context) })
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}

/// The exercise line on a day: the session, how it's going, and its tag. Rest days are quieter.
struct ExerciseRow: View {
    let day: PlannedDay
    let state: DayState
    var open: () -> Void

    private var symbol: String {
        switch day.kind {
        case .strengthA, .strengthB: "figure.strengthtraining.traditional"
        case .walk: "figure.walk"
        case .hiit: "figure.highintensity.intervaltraining"
        case .longCardio: "figure.outdoor.cycle"
        case .rest: "bed.double"
        }
    }

    var body: some View {
        Button(action: open) {
            AdaptiveStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.subheadline)
                    .foregroundStyle(day.kind.isRest ? Color.muted : Color.info)
                    .frame(width: 36, height: 36)
                    .background(day.kind.isRest ? Color.bg : Color.infotint, in: .rect(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("EXERCISE")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.muted)
                    Text(state.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(state.isMovedAway || day.kind.isRest ? Color.muted : Color.ink)
                    if !state.subtitle.isEmpty {
                        Text(state.subtitle).font(.caption).foregroundStyle(.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !day.kind.isRest {
                    Text(state.tag)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .foregroundStyle(state.tagForeground)
                        .background(state.tagBackground, in: .rect(cornerRadius: 8))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(day.kind.isRest)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(["Exercise", state.title, state.subtitle, day.kind.isRest ? "" : state.tag]
            .filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityHint(day.kind.isRest ? "" : "Opens the workout")
    }
}

/// How a day's session reads. Neutral wording: a missed session is "not recorded", never failed.
struct DayState {
    var title: String
    var subtitle: String
    var tag: String
    var isMovedAway = false
    var tagForeground: Color = .ink2
    var tagBackground: Color = .seg

    init(_ day: PlannedDay, week: [PlannedDay], workouts: [WorkoutRecord], marked: Set<Date>) {
        let calendar = Calendar.current
        title = day.kind.title
        subtitle = day.kind.subtitle
        tag = day.kind.tag.rawValue
        if day.kind == .rest { subtitle = calendar.isDateInWeekend(day.date) ? "" : day.kind.subtitle }
        if day.kind.tag == .fitnessPlus {
            tagForeground = .info
            tagBackground = .infotint
        }
        if let from = day.movedFrom {
            subtitle = "Moved from \(from.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "en_GB")))) · \(day.kind.subtitle)"
        }
        if TrainingPlanner.isDone(day, workouts: workouts, marked: marked) {
            subtitle = "\(day.kind.minutes) min · done"
            tag = SessionTag.done.rawValue
            tagForeground = .accenttext
            tagBackground = .accenttint
            return
        }
        guard !day.kind.isRest, calendar.startOfDay(for: day.date) < calendar.startOfDay(for: .now) else { return }
        if let moved = week.first(where: { $0.movedFrom == day.date }) {
            subtitle = "Moved to \(moved.date.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "en_GB"))))"
            isMovedAway = true
        } else {
            subtitle = "Not recorded"
        }
    }
}
