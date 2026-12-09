import SwiftData
import SwiftUI

/// The sessions added to a day (LARD-101), under the plan's own session on Today, Week and Fitness,
/// and "Add another session". Each opens its own workout and has its own "done".
struct DayExtras: View {
    let date: Date
    /// The plan's session that day, so a Health workout isn't counted for both.
    var main: PlannedDay?
    var showsAdd = true

    @Environment(\.modelContext) private var context
    @Environment(HealthModel.self) private var health
    @Query(sort: \ExtraSession.addedAt) private var all: [ExtraSession]
    @AppStorage(WorkoutDecisions.defaultsKey) private var storedDecisions = Data()
    private var decisions: WorkoutDecisions {
        (try? JSONDecoder().decode(WorkoutDecisions.self, from: storedDecisions)) ?? .init()
    }
    @Query(sort: \FitnessPlanRecord.createdAt, order: .reverse) private var plans: [FitnessPlanRecord]
    @Query private var marks: [SessionMark]
    @State private var adding = false
    @State private var opened: ExtraSession?

    private var calendar: Calendar { TrainingPlanner.calendar }
    private var extras: [ExtraSession] { all.filter { calendar.isDate($0.day, inSameDayAs: date) } }

    private var duplicates: [DuplicateSuggestion] {
        ExtraPlan.duplicates(on: date, extras: extras.map(\.plan), main: main, workouts: health.snapshot.workouts,
                             marked: Set(marks.map(\.day)), decisions: decisions, calendar: calendar)
    }

    private var unplanned: [WorkoutRecord] {
        ExtraPlan.unplanned(on: date, extras: extras.map(\.plan), main: main, workouts: health.snapshot.workouts,
                            marked: Set(marks.map(\.day)), decisions: decisions, calendar: calendar)
    }

    /// Workouts that counted for a session that day, listed too so every Health workout shows (LARD-141).
    private var counted: [WorkoutRecord] {
        ExtraPlan.counted(on: date, extras: extras.map(\.plan), main: main, workouts: health.snapshot.workouts,
                          marked: Set(marks.map(\.day)), decisions: decisions, calendar: calendar)
    }

    var body: some View {
        let done = ExtraPlan.done(extras.map(\.plan), main: main, workouts: health.snapshot.workouts,
                                  marked: Set(marks.map(\.day)), decisions: decisions, calendar: calendar)
        VStack(spacing: 0) {
            ForEach(extras) { extra in
                let plan = extra.plan
                ExerciseRow(day: plan.planned,
                            state: DayState(plan.planned, week: [], workouts: [],
                                            marked: done.contains(plan.id) ? [calendar.startOfDay(for: date)] : []),
                            label: "ALSO", extra: extra) { opened = extra }
            }
            ForEach(Array(counted.enumerated()), id: \.offset) { _, workout in
                UnplannedWorkoutRow(workout: workout, label: "COUNTED FOR YOUR PLAN")
            }
            ForEach(Array(unplanned.enumerated()), id: \.offset) { _, workout in
                UnplannedWorkoutRow(workout: workout)
            }
            DuplicateWorkoutCards(suggestions: duplicates)
            if showsAdd, SessionChoice.canChange(date) {
                Button { adding = true } label: {
                    Label("Add another session", systemImage: "plus")
                        .font(.dm(.subheadline).weight(.semibold))
                        .foregroundStyle(.accenttext)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 6)
                        .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityHint("A second session that day, like a run as well as weights")
            }
        }
        .sheet(isPresented: $adding) { SessionPickerSheet(date: date, adding: true) }
        .sheet(item: $opened) { extra in
            NavigationStack {
                let plan = extra.plan
                WorkoutView(day: plan.planned,
                            week: TrainingPlanner.weekNumber(planStart: plans.first?.startDate ?? .now, on: date),
                            isDone: done.contains(plan.id), isMarked: extra.doneAt != nil,
                            setMarked: { TrainingRecords.setExtraDone($0, extra: extra, context: context) })
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Close") { opened = nil } }
                    }
            }
        }
    }
}

/// A workout from Apple Health (LARD-106): one that nothing in the plan used, e.g. a run on a rest
/// day, or one that counted for a planned session. Tapping it opens its breakdown (LARD-113).
struct UnplannedWorkoutRow: View {
    let workout: WorkoutRecord
    var label = "FROM APPLE HEALTH"
    @Environment(HealthModel.self) private var health
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 12) {
                Image(systemName: workout.activity.symbol)
                    .font(.dm(.subheadline))
                    .foregroundStyle(.accenttext)
                    .frame(width: 36, height: 36)
                    .background(Color.accenttint, in: .rect(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.dm(.caption2).weight(.semibold))
                        .foregroundStyle(.muted)
                    Text(workout.title)
                        .font(.dm(.subheadline).weight(.medium))
                        .foregroundStyle(.ink)
                    Text(detail)
                        .font(.dm(.caption))
                        .foregroundStyle(.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.accenttext)
                    .accessibilityHidden(true)
                Image(systemName: "chevron.right")
                    .font(.dm(.caption).weight(.semibold))
                    .foregroundStyle(.muted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 52)
            .padding(.vertical, 6)
            .padding(.horizontal, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(workout.title), done. \(detail). From Apple Health")
        .accessibilityHint("Shows the workout's breakdown")
        .contextMenu {
            Button("Hide workout", systemImage: "eye.slash") { withLarderAnimation { health.hide(workout) } }
        }
        .accessibilityAction(named: "Hide workout") { health.hide(workout) }
        .sheet(isPresented: $showing) { HealthWorkoutSheet(workout: workout) }
    }

    private var detail: String {
        [workout.start.formatted(date: .omitted, time: .shortened), "\(workout.minutes) min",
         workout.kcal.map { "\($0) kcal" }].compactMap { $0 }.joined(separator: " · ")
    }
}
