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
    @Query(sort: \FitnessPlanRecord.createdAt, order: .reverse) private var plans: [FitnessPlanRecord]
    @Query private var marks: [SessionMark]
    @State private var adding = false
    @State private var opened: ExtraSession?

    private var calendar: Calendar { TrainingPlanner.calendar }
    private var extras: [ExtraSession] { all.filter { calendar.isDate($0.day, inSameDayAs: date) } }

    var body: some View {
        let done = ExtraPlan.done(extras.map(\.plan), main: main, workouts: health.snapshot.workouts,
                                  marked: Set(marks.map(\.day)), calendar: calendar)
        VStack(spacing: 0) {
            ForEach(extras) { extra in
                let plan = extra.plan
                ExerciseRow(day: plan.planned,
                            state: DayState(plan.planned, week: [], workouts: [],
                                            marked: done.contains(plan.id) ? [calendar.startOfDay(for: date)] : []),
                            label: "ALSO", extra: extra) { opened = extra }
            }
            if showsAdd, SessionChoice.canChange(date) {
                Button { adding = true } label: {
                    Label("Add another session", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.accenttext)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 6)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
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
