import SwiftData
import SwiftUI

/// One day's training, opened from the Today, Week or Fitness tab (LARD-107): every session that
/// day, each with Change and Remove, "Add another session", and workouts from Apple Health that
/// weren't planned. Tapping a session opens its workout. Today and later can be changed; earlier
/// days are a record of what happened.
struct TrainingDayScreen: View {
    let date: Date

    var body: some View {
        WithTraining(dates: [date]) { schedule in
            TrainingDayList(date: date, schedule: schedule)
        }
    }
}

/// Which workout is open, by value (LARD-102).
enum DaySessionRoute: Hashable {
    case main
    case extra(UUID)
}

private struct TrainingDayList: View {
    let date: Date
    let schedule: TrainingSchedule

    @Environment(\.modelContext) private var context
    @Environment(HealthModel.self) private var health
    @Query(sort: \ExtraSession.addedAt) private var allExtras: [ExtraSession]
    @AppStorage(WorkoutDecisions.defaultsKey) private var storedDecisions = Data()
    private var decisions: WorkoutDecisions {
        (try? JSONDecoder().decode(WorkoutDecisions.self, from: storedDecisions)) ?? .init()
    }
    @State private var route: DaySessionRoute?
    @State private var changing: ExtraSession?
    @State private var changingMain = false
    @State private var adding = false

    private var calendar: Calendar { TrainingPlanner.calendar }
    private var main: PlannedDay? { schedule.day(on: date) }
    private var extras: [ExtraSession] { allExtras.filter { calendar.isDate($0.day, inSameDayAs: date) } }
    private var canChange: Bool { SessionChoice.canChange(date) }
    private var done: Set<UUID> {
        ExtraPlan.done(extras.map(\.plan), main: main, workouts: health.snapshot.workouts,
                       marked: schedule.marked, decisions: decisions, calendar: calendar)
    }
    private var unplanned: [WorkoutRecord] {
        ExtraPlan.unplanned(on: date, extras: extras.map(\.plan), main: main, workouts: health.snapshot.workouts,
                            marked: schedule.marked, decisions: decisions, calendar: calendar)
    }

    private var duplicates: [DuplicateSuggestion] {
        ExtraPlan.duplicates(on: date, extras: extras.map(\.plan), main: main, workouts: health.snapshot.workouts,
                             marked: schedule.marked, decisions: decisions, calendar: calendar)
    }

    /// The day's other Health workouts: the ones that counted for a planned session (LARD-113).
    private var counted: [WorkoutRecord] {
        ExtraPlan.counted(on: date, extras: extras.map(\.plan), main: main, workouts: health.snapshot.workouts,
                          marked: schedule.marked, decisions: decisions, calendar: calendar)
    }

    /// The workout's own numbers under a planned session it replaced (LARD-111).
    private func replacedLine(_ target: PlannedTarget) -> String? {
        decisions.workout(for: target, in: health.snapshot.workouts).map(DuplicateText.replacedLine)
    }

    var body: some View {
        List {
            Section {
                if let main {
                    sessionRow(main, state: replaced(schedule.state(for: main), .main(calendar.startOfDay(for: main.date))), label: extras.isEmpty ? nil : "PLANNED",
                               open: main.kind.isRest ? nil : { route = .main }) {
                        if canChange {
                            Button(main.kind.isRest ? "Pick a session…" : "Change…", systemImage: "arrow.triangle.2.circlepath") {
                                changingMain = true
                            }
                            if !main.kind.isRest {
                                // A rest day only when it's the day's only session.
                                Button(extras.isEmpty ? "Remove (make it a rest day)" : "Remove", systemImage: "minus.circle",
                                       role: .destructive) {
                                    withLarderAnimation { TrainingRecords.removeMain(on: date, extras: extras, context: context) }
                                }
                            }
                        }
                    }
                }
                ForEach(extras) { extra in
                    let plan = extra.plan
                    sessionRow(plan.planned,
                               state: replaced(DayState(plan.planned, week: [], workouts: [],
                                                        marked: done.contains(plan.id) ? [calendar.startOfDay(for: date)] : []),
                                               .extra(plan.id)),
                               label: "ALSO", open: { route = .extra(extra.id) }) {
                        if canChange {
                            Button("Change…", systemImage: "arrow.triangle.2.circlepath") { changing = extra }
                        }
                        Button("Remove", systemImage: "minus.circle", role: .destructive) {
                            withLarderAnimation { TrainingRecords.removeExtra(extra, context: context) }
                        }
                    }
                }
                DuplicateWorkoutCards(suggestions: duplicates)
                    .listRowInsets(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10))
                ForEach(Array(unplanned.enumerated()), id: \.offset) { _, workout in
                    UnplannedWorkoutRow(workout: workout)
                        .listRowInsets(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10))
                }
                if canChange {
                    Button { adding = true } label: {
                        Label("Add another session", systemImage: "plus")
                            .font(.dm(.body).weight(.semibold))
                            .foregroundStyle(.accenttext)
                            .frame(minHeight: 44)
                    }
                    .accessibilityHint("A second session that day, like a run as well as weights")
                }
            } footer: {
                if !unplanned.isEmpty {
                    Text("Workouts from Apple Health that weren't in the plan still count.")
                } else if canChange {
                    Text("Tap a session to start it. Workouts from your Apple Watch show here too.")
                }
            }
            if !counted.isEmpty {
                Section {
                    ForEach(Array(counted.enumerated()), id: \.offset) { _, workout in
                        UnplannedWorkoutRow(workout: workout, label: "COUNTED FOR YOUR PLAN")
                            .listRowInsets(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10))
                    }
                } header: {
                    Text("Recorded in Apple Health")
                } footer: {
                    Text("Tap a workout to see its heart rate, pace and time in each zone. Touch and hold to hide one, like an accidental start.")
                }
            }
            let hidden = health.hiddenWorkouts(on: date)
            if !hidden.isEmpty {
                Section {
                    ForEach(Array(hidden.enumerated()), id: \.offset) { _, workout in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(workout.title).font(.dm(.subheadline).weight(.medium)).foregroundStyle(.ink)
                                Text("\(workout.start.formatted(date: .omitted, time: .shortened)) · \(workout.minutes) min")
                                    .font(.dm(.caption)).foregroundStyle(.muted)
                            }
                            Spacer()
                            Button("Show again") { withLarderAnimation { health.unhide(workout) } }
                                .font(.dm(.subheadline).weight(.semibold))
                                .foregroundStyle(.accenttext)
                                .frame(minHeight: 44)
                                .buttonStyle(.pressable)
                        }
                    }
                } header: {
                    Text("Hidden")
                } footer: {
                    Text("Hidden workouts stay in Apple Health and don't count for your plan. Your calorie burn still comes from Health.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .clearOfTabBars()
        .background(Color.bg)
        .navigationTitle(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $route) { route in workout(route) }
        .sheet(isPresented: $changingMain) { SessionPickerSheet(date: date) }
        .sheet(isPresented: $adding) { SessionPickerSheet(date: date, adding: true) }
        .sheet(item: $changing) { extra in SessionPickerSheet(date: date, extra: extra) }
    }

    private func replaced(_ state: DayState, _ target: PlannedTarget) -> DayState {
        var state = state
        if let line = replacedLine(target) { state.subtitle = line }
        return state
    }

    /// A session with its tag, opening its workout, and a ⋯ menu of what can be done to it.
    private func sessionRow<Actions: View>(_ day: PlannedDay, state: DayState, label: String?, open: (() -> Void)?,
                                           @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 4) {
            Button { open?() } label: {
                HStack(spacing: 12) {
                    Image(systemName: day.kind.symbol)
                        .font(.dm(.subheadline))
                        .foregroundStyle(day.kind.isRest ? Color.muted : Color.info)
                        .frame(width: 36, height: 36)
                        .background(day.kind.isRest ? Color.bg : Color.infotint, in: .rect(cornerRadius: 9))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        if let label {
                            Text(label).font(.dm(.caption2).weight(.semibold)).foregroundStyle(.muted)
                        }
                        Text(state.title)
                            .font(.dm(.subheadline).weight(.medium))
                            .foregroundStyle(day.kind.isRest ? Color.muted : Color.ink)
                        if !state.subtitle.isEmpty {
                            Text(state.subtitle).font(.dm(.caption)).foregroundStyle(.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !day.kind.isRest {
                        Text(state.tag)
                            .font(.dm(.caption2).weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .foregroundStyle(state.tagForeground)
                            .background(state.tagBackground, in: .rect(cornerRadius: 8))
                    }
                    if open != nil {
                        Image(systemName: "chevron.right")
                            .font(.dm(.caption).weight(.semibold))
                            .foregroundStyle(.muted)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 52)
                .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            .disabled(open == nil)
            Menu {
                actions()
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.dm(.body))
                    .foregroundStyle(.accenttext)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Options for \(state.title)")
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func workout(_ route: DaySessionRoute) -> some View {
        switch route {
        case .main:
            if let main {
                WorkoutView(day: main, week: schedule.weekNumber(on: main.date),
                            isDone: schedule.isDone(main), isMarked: schedule.isMarked(main),
                            setMarked: { TrainingRecords.setMarked($0, day: main, context: context) })
                    .navigationBarTitleDisplayMode(.inline)
            }
        case .extra(let id):
            if let extra = extras.first(where: { $0.id == id }) {
                let plan = extra.plan
                WorkoutView(day: plan.planned, week: schedule.weekNumber(on: date),
                            isDone: done.contains(plan.id), isMarked: extra.doneAt != nil,
                            setMarked: { TrainingRecords.setExtraDone($0, extra: extra, context: context) })
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}

extension SessionKind {
    var symbol: String {
        switch self {
        case .strengthA, .strengthB: "figure.strengthtraining.traditional"
        case .walk: "figure.walk"
        case .hiit: "figure.highintensity.intervaltraining"
        case .longCardio: "figure.outdoor.cycle"
        case .rest: "bed.double"
        }
    }
}

#Preview("Training day · light") {
    NavigationStack { TrainingDayScreen(date: .now) }
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Training day · dark") {
    NavigationStack { TrainingDayScreen(date: .now) }
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}
