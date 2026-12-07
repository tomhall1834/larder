import Foundation
import Testing
@testable import Larder

/// LARD-106: Apple Watch workouts that weren't planned still show on the day.
@Suite struct UnplannedWorkoutTests {
    private let calendar = TrainingPlanner.calendar
    private var monday: Date { calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 818_000_000)) }

    private func at(_ hour: Int, _ activity: WorkoutActivity, _ minutes: Int, name: String? = nil) -> WorkoutRecord {
        WorkoutRecord(start: monday.addingTimeInterval(Double(hour) * 3600), minutes: minutes, activity: activity,
                      name: name, kcal: minutes * 8)
    }

    @Test func aRunOnARestDayShows() {
        let rest = PlannedDay(date: monday, kind: .rest)
        let run = at(7, .run, 30)
        let left = ExtraPlan.unplanned(on: monday, extras: [], main: rest, workouts: [run], marked: [], calendar: calendar)
        #expect(left == [run])
        #expect(left[0].title == "Run")
    }

    @Test func workoutsThePlanUsedDontShowTwice() {
        let gym = PlannedDay(date: monday, kind: .strengthA)
        let weights = at(18, .strength, 35)
        let squash = at(12, .other, 45, name: "Squash")
        let run = at(7, .run, 25)
        let walkExtra = ExtraPlan(id: UUID(), day: monday, kind: .walk, custom: nil, addedAt: monday, doneAt: nil)
        let left = ExtraPlan.unplanned(on: monday, extras: [walkExtra], main: gym, workouts: [weights, squash, run],
                                       marked: [], calendar: calendar)
        // Weights go to Strength A, the run to the added walk; squash wasn't planned.
        #expect(left.map(\.title) == ["Squash"])
        // Another day's workouts aren't shown.
        let tuesday = calendar.date(byAdding: .day, value: 1, to: monday)!
        #expect(ExtraPlan.unplanned(on: tuesday, extras: [], main: nil, workouts: [run], marked: [], calendar: calendar).isEmpty)
    }

    @Test func aSessionTickedByHandIsntShownAgainFromHealth() {
        let gym = PlannedDay(date: monday, kind: .strengthA)
        let weights = at(18, .strength, 35)
        let left = ExtraPlan.unplanned(on: monday, extras: [], main: gym, workouts: [weights], marked: [monday],
                                       calendar: calendar)
        #expect(left.isEmpty)
    }
}
