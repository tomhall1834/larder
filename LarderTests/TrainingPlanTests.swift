import Foundation
import HealthKit
import Testing
import WorkoutKit
@testable import Larder

@Suite("Training plan")
struct TrainingPlanTests {
    let calendar = TrainingPlanner.calendar
    /// Monday 7 Dec 2026.
    var monday: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 7))! }
    func day(_ offset: Int, hour: Int = 0) -> Date {
        calendar.date(byAdding: .hour, value: hour, to: calendar.date(byAdding: .day, value: offset, to: monday)!)!
    }

    @Test func everyTemplateKeepsHardDaysApartIncludingIntoNextWeek() {
        for sessions in 1...7 {
            let kinds = TrainingPlanner.template(sessions: sessions)
            #expect(kinds.count == 7)
            #expect(!TrainingPlanner.hasBackToBackHardDays(kinds + kinds), "sessions \(sessions)")
            #expect(kinds.contains(.rest))
        }
        #expect(TrainingPlanner.template(sessions: 3).filter { !$0.isRest }.count == 3)
        #expect(TrainingPlanner.template(sessions: 4).filter { !$0.isRest }.count == 4)
        #expect(TrainingPlanner.template(sessions: 5).filter { !$0.isRest }.count == 5)
    }

    @Test func fiveSessionWeekMatchesTheDesign() {
        let week = TrainingPlanner.week(containing: day(3, hour: 12), sessions: 5, calendar: calendar)
        #expect(week.map(\.kind) == [.strengthA, .walk, .hiit, .rest, .strengthB, .longCardio, .rest])
        #expect(week.first?.date == monday)
    }

    @Test func weekNumbersCountFromThePlanStart() {
        #expect(TrainingPlanner.weekNumber(planStart: day(2), on: day(6), calendar: calendar) == 1)
        #expect(TrainingPlanner.weekNumber(planStart: day(2), on: day(7), calendar: calendar) == 2)
        #expect(TrainingPlanner.weekNumber(planStart: day(-14), on: day(0), calendar: calendar) == 3)
        #expect(TrainingPlanner.weekNumber(planStart: day(10), on: day(0), calendar: calendar) == 1)
    }

    @Test func healthWorkoutsAndMarksCountAsDone() {
        let week = TrainingPlanner.week(containing: monday, sessions: 5, calendar: calendar)
        let strength = WorkoutRecord(start: day(0, hour: 7), minutes: 31, activity: .strength)
        let plus = WorkoutRecord(start: day(2, hour: 18), minutes: 20, activity: .other, isFitnessPlus: true)
        let shortWalk = WorkoutRecord(start: day(1, hour: 9), minutes: 10, activity: .walk)
        #expect(TrainingPlanner.isDone(week[0], workouts: [strength], marked: [], calendar: calendar))
        #expect(TrainingPlanner.isDone(week[2], workouts: [plus], marked: [], calendar: calendar))
        #expect(!TrainingPlanner.isDone(week[1], workouts: [shortWalk], marked: [], calendar: calendar))
        #expect(TrainingPlanner.isDone(week[1], workouts: [], marked: [day(1)], calendar: calendar))
        #expect(!TrainingPlanner.isDone(week[3], workouts: [strength], marked: [day(3)], calendar: calendar))
        // A strength workout on the wrong day doesn't count.
        #expect(!TrainingPlanner.isDone(week[4], workouts: [strength], marked: [], calendar: calendar))
    }

    @Test func missedWalkMovesToTheNextRestDay() {
        let week = TrainingPlanner.week(containing: monday, sessions: 5, calendar: calendar)
        let done = [WorkoutRecord(start: day(0, hour: 7), minutes: 30, activity: .strength)]
        let adjusted = TrainingPlanner.adjusted(week, workouts: done, marked: [], today: day(2, hour: 9), calendar: calendar)
        #expect(adjusted[3].kind == .walk)
        #expect(adjusted[3].movedFrom == day(1))
        #expect(adjusted[6].kind == .rest)
    }

    @Test func missedStrengthNeverLandsNextToAHardDay() {
        // Missed Monday's strength, and it's Tuesday. Thursday sits between HIIT and Strength B,
        // and Sunday is next to next Monday's strength, so it can't move: it's dropped.
        let week = TrainingPlanner.week(containing: monday, sessions: 5, calendar: calendar)
        let adjusted = TrainingPlanner.adjusted(week, workouts: [], marked: [], today: day(1, hour: 9), calendar: calendar)
        #expect(adjusted[3].kind == .rest && adjusted[6].kind == .rest)
        #expect(!TrainingPlanner.hasBackToBackHardDays(adjusted.map(\.kind)))
    }

    @Test func missedStrengthMovesWhenThereIsSafeRoom() {
        // Four sessions: Mon A, Tue walk, Wed rest, Thu rest, Fri B, Sat long, Sun rest.
        let week = TrainingPlanner.week(containing: monday, sessions: 4, calendar: calendar)
        let adjusted = TrainingPlanner.adjusted(week, workouts: [], marked: [], today: day(1, hour: 9), calendar: calendar)
        #expect(adjusted[2].kind == .strengthA && adjusted[2].movedFrom == day(0))
        let spacing = adjusted.enumerated().map { $0.offset == 0 ? SessionKind.rest : $0.element.kind }
        #expect(!TrainingPlanner.hasBackToBackHardDays(spacing))
        #expect(adjusted.contains { $0.kind.isRest && $0.date > day(1) })
    }

    @Test func alwaysLeavesARestDayAndNeverStacksHardDays() {
        for sessions in TrainingPlanner.sessionChoices {
            let week = TrainingPlanner.week(containing: monday, sessions: sessions, calendar: calendar)
            for todayOffset in 0...6 {
                let adjusted = TrainingPlanner.adjusted(week, workouts: [], marked: [], today: day(todayOffset, hour: 9), calendar: calendar)
                let missed = Set(adjusted.indices.filter { $0 < todayOffset && !adjusted[$0].kind.isRest })
                let spacing = adjusted.enumerated().map { missed.contains($0.offset) ? SessionKind.rest : $0.element.kind } + [.strengthA]
                #expect(!TrainingPlanner.hasBackToBackHardDays(spacing), "sessions \(sessions) today \(todayOffset)")
                let rests = adjusted.enumerated().filter { $0.element.kind.isRest && !missed.contains($0.offset) }
                #expect(!rests.isEmpty)
            }
        }
    }

    @Test func doneSessionsDontMove() {
        let week = TrainingPlanner.week(containing: monday, sessions: 5, calendar: calendar)
        let adjusted = TrainingPlanner.adjusted(week, workouts: [], marked: [day(0), day(1)], today: day(3, hour: 9), calendar: calendar)
        #expect(adjusted.allSatisfy { $0.movedFrom != day(0) && $0.movedFrom != day(1) })
    }

    @Test func sessionsGetAHarderOverEightWeeks() {
        let early = SessionContent.exercises(for: .strengthB, week: 1)
        let middle = SessionContent.exercises(for: .strengthB, week: 3)
        let late = SessionContent.exercises(for: .strengthB, week: 7)
        #expect(early[0].sets == 2 && middle[0].sets == 3 && late[0].sets == 3)
        #expect(middle[0].reps == 10 && late[0].reps == 12)
        #expect(middle[0].dose == "3 × 10")
        #expect(middle[1].dose == "3 × 10 each")
        #expect(SessionContent.exercises(for: .strengthB, week: 3).last?.dose == "3 × 30 s")
        #expect(SessionContent.exercises(for: .strengthB, week: 20).last?.seconds == 60)
        #expect(SessionContent.exercises(for: .walk, week: 1)[0].dose == "45 min")
    }

    @Test func strengthGoesToTheWatchAsACustomWorkout() throws {
        let exercises = SessionContent.exercises(for: .strengthB, week: 3)
        let workout = WatchWorkout.strength(.strengthB, exercises: exercises)
        #expect(workout.activity == .traditionalStrengthTraining)
        #expect(workout.blocks.count == exercises.count)
        #expect(workout.blocks.allSatisfy { $0.iterations == 3 && $0.steps.count == 2 })
        #expect(workout.blocks[0].steps[0].step.displayName == "Goblet squat × 10")
        #expect(workout.blocks.last?.steps[0].step.goal == .time(30, .seconds))
        #expect(CustomWorkout.supportsActivity(.traditionalStrengthTraining))
        #expect(WatchWorkout.plan(for: .hiit, exercises: []) == nil)
        #expect(WatchWorkout.plan(for: .rest, exercises: []) == nil)
        #expect(WatchWorkout.plan(for: .walk, exercises: []) != nil)
    }

    @Test func fitnessHelpNamesTheKindAndLength() {
        #expect(FitnessLink.help(for: .hiit) == "Open the Fitness app and choose a 20-minute HIIT workout.")
        for kind in SessionKind.allCases {
            #expect(GuardrailWording.avoidedWords(in: FitnessLink.help(for: kind) + kind.title + kind.subtitle).isEmpty)
        }
    }
}
