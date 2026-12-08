import Foundation
import Testing
@testable import Larder

/// LARD-141: Tommy recorded three workouts in a day, one a 2 minute accidental start, and Today
/// showed two. Every Health workout now shows once, and a short one can be hidden.
@MainActor
@Suite struct AllWorkoutsShowTests {
    private let calendar = TrainingPlanner.calendar
    private var monday: Date { calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 818_000_000)) }

    private func at(_ hour: Double, _ activity: WorkoutActivity, _ minutes: Int) -> WorkoutRecord {
        WorkoutRecord(start: monday.addingTimeInterval(hour * 3600), minutes: minutes, activity: activity,
                      kcal: minutes * 8, healthID: UUID())
    }

    private func listed(_ workouts: [WorkoutRecord], main: PlannedDay) -> [WorkoutRecord] {
        ExtraPlan.counted(on: monday, extras: [], main: main, workouts: workouts, marked: [], calendar: calendar)
            + ExtraPlan.unplanned(on: monday, extras: [], main: main, workouts: workouts, marked: [], calendar: calendar)
            + ExtraPlan.duplicates(on: monday, extras: [], main: main, workouts: workouts, marked: [], calendar: calendar)
                .map(\.workout)
    }

    @Test func threeWorkoutsIncludingATwoMinuteOneAllShow() {
        let gym = PlannedDay(date: monday, kind: .strengthA)
        let accidental = at(7, .strength, 2)
        let weights = at(7.1, .strength, 48)
        let walk = at(17, .walk, 35)
        let all = [accidental, weights, walk]
        let shown = listed(all, main: gym)
        #expect(shown.count == 3)
        #expect(Set(shown.map(WorkoutMatch.key)) == Set(all.map(WorkoutMatch.key)))
    }

    @Test func theLongestMatchingWorkoutCountsForThePlan() {
        let gym = PlannedDay(date: monday, kind: .strengthA)
        let accidental = at(7, .strength, 2)
        let weights = at(7.1, .strength, 48)
        let counted = ExtraPlan.counted(on: monday, extras: [], main: gym, workouts: [accidental, weights],
                                        marked: [], calendar: calendar)
        #expect(counted == [weights])
        let left = ExtraPlan.unplanned(on: monday, extras: [], main: gym, workouts: [accidental, weights],
                                       marked: [], calendar: calendar)
        #expect(left == [accidental])
    }

    @Test func hidingAWorkoutTakesItOutButKeepsItInHealth() {
        let defaults = UserDefaults(suiteName: "AllWorkoutsShowTests")!
        defaults.removePersistentDomain(forName: "AllWorkoutsShowTests")
        let accidental = at(7, .strength, 2)
        let weights = at(7.1, .strength, 48)
        var snapshot = HealthSnapshot()
        snapshot.todayActiveKcal = 610
        snapshot.workouts = [accidental, weights]
        let model = HealthModel.preview(snapshot, defaults: defaults)

        model.hide(accidental)
        #expect(model.snapshot.workouts == [weights])
        #expect(model.hiddenWorkouts(on: monday, calendar: calendar) == [accidental])
        // Calorie burn is Health's active energy, untouched by hiding.
        #expect(model.snapshot.todayActiveKcal == 610)
        // Kept across launches.
        #expect(HealthModel.preview(snapshot, defaults: defaults).snapshot.workouts == [weights])

        model.unhide(accidental)
        #expect(model.snapshot.workouts.count == 2)
        defaults.removePersistentDomain(forName: "AllWorkoutsShowTests")
    }
}
