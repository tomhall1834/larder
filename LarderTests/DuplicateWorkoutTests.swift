import Foundation
import Testing
@testable import Larder

/// LARD-111: a Watch run close to the planned run is offered as a replacement, not added silently.
@Suite struct DuplicateWorkoutTests {
    private let calendar = TrainingPlanner.calendar
    private var monday: Date { calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 818_000_000)) }

    private func at(_ hour: Int, _ activity: WorkoutActivity, _ minutes: Int) -> WorkoutRecord {
        WorkoutRecord(start: monday.addingTimeInterval(Double(hour) * 3600), minutes: minutes, activity: activity,
                      kcal: minutes * 8)
    }

    /// Tommy's 07/12 case: an added 30-minute run, and a 25-minute run from the Watch.
    private var plannedRun: ExtraPlan {
        let custom = CustomSession(title: "Easy run", type: .cardio, minutes: 30, focus: "Easy pace", exercises: [])
        return ExtraPlan(id: UUID(), day: monday, kind: .longCardio, custom: custom, addedAt: monday, doneAt: nil)
    }

    @Test func similarMeansSameActivityDayAndLength() {
        let planned = PlannedDay(date: monday, kind: .longCardio)
        // Planned for 60 minutes: 42 to 78 count as the same session.
        #expect(WorkoutMatch.isSimilar(at(7, .run, 45), to: planned))
        #expect(WorkoutMatch.isSimilar(at(7, .run, 78), to: planned))
        #expect(!WorkoutMatch.isSimilar(at(7, .run, 25), to: planned))
        #expect(!WorkoutMatch.isSimilar(at(7, .run, 30), to: PlannedDay(date: monday, kind: .strengthA)))
        #expect(!WorkoutMatch.isSimilar(at(7, .run, 10), to: planned))
        let tuesday = calendar.date(byAdding: .day, value: 1, to: monday)!
        #expect(!WorkoutMatch.isSimilar(at(7, .run, 60), to: PlannedDay(date: tuesday, kind: .longCardio)))
    }

    @Test func aCloseRunIsOfferedNotShownTwice() {
        let run = at(7, .run, 25)
        let extras = [plannedRun]
        let offered = ExtraPlan.duplicates(on: monday, extras: extras, main: nil, workouts: [run], marked: [], calendar: calendar)
        #expect(offered.map(\.workout) == [run])
        #expect(offered.first?.target == .extra(extras[0].id))
        #expect(ExtraPlan.unplanned(on: monday, extras: extras, main: nil, workouts: [run], marked: [], calendar: calendar).isEmpty)
        #expect(ExtraPlan.done(extras, main: nil, workouts: [run], marked: [], calendar: calendar).isEmpty)
        #expect(DuplicateText.title(offered[0]) == "You had a planned easy run today. Replace it with this run?")
    }

    @Test func anExactMatchIsAutomatic() {
        let run = at(7, .run, 32)
        let extras = [plannedRun]
        #expect(ExtraPlan.duplicates(on: monday, extras: extras, main: nil, workouts: [run], marked: [], calendar: calendar).isEmpty)
        #expect(ExtraPlan.done(extras, main: nil, workouts: [run], marked: [], calendar: calendar) == [extras[0].id])
    }

    @Test func replaceTicksThePlannedSessionWithTheWorkout() {
        let run = at(7, .run, 25)
        let extras = [plannedRun]
        var decisions = WorkoutDecisions()
        decisions.replaced[WorkoutMatch.key(run)] = .extra(extras[0].id)
        #expect(ExtraPlan.done(extras, main: nil, workouts: [run], marked: [], decisions: decisions, calendar: calendar) == [extras[0].id])
        #expect(ExtraPlan.unplanned(on: monday, extras: extras, main: nil, workouts: [run], marked: [], decisions: decisions, calendar: calendar).isEmpty)
        #expect(ExtraPlan.duplicates(on: monday, extras: extras, main: nil, workouts: [run], marked: [], decisions: decisions, calendar: calendar).isEmpty)
        #expect(decisions.workout(for: .extra(extras[0].id), in: [run]) == run)
        #expect(DuplicateText.replacedLine(run) == "Done: run · 25 min · 200 kcal")
    }

    @Test func replacingThePlansOwnSession() {
        // A short 20-minute ride planned; a 16-minute ride is too short to count by itself.
        let main = PlannedDay(date: monday, kind: .longCardio,
                              custom: CustomSession(title: "Short ride", type: .cardio, minutes: 20, focus: "", exercises: []))
        let ride = at(17, .cycle, 16)
        let offered = ExtraPlan.duplicates(on: monday, extras: [], main: main, workouts: [ride], marked: [], calendar: calendar)
        #expect(offered.first?.target == .main(monday))
        var decisions = WorkoutDecisions()
        decisions.replaced[WorkoutMatch.key(ride)] = .main(monday)
        #expect(ExtraPlan.unplanned(on: monday, extras: [], main: main, workouts: [ride], marked: [monday],
                                    decisions: decisions, calendar: calendar).isEmpty)
    }

    @Test func keepBothShowsTheWorkoutSeparately() {
        let run = at(7, .run, 25)
        let extras = [plannedRun]
        var decisions = WorkoutDecisions()
        decisions.kept.insert(WorkoutMatch.key(run))
        #expect(ExtraPlan.duplicates(on: monday, extras: extras, main: nil, workouts: [run], marked: [], decisions: decisions, calendar: calendar).isEmpty)
        #expect(ExtraPlan.unplanned(on: monday, extras: extras, main: nil, workouts: [run], marked: [], decisions: decisions, calendar: calendar) == [run])
        #expect(ExtraPlan.done(extras, main: nil, workouts: [run], marked: [], decisions: decisions, calendar: calendar).isEmpty)
    }

    @Test func differentKindsAreNeverOffered() {
        let squash = WorkoutRecord(start: monday.addingTimeInterval(12 * 3600), minutes: 30, activity: .other, name: "Squash")
        let weights = at(18, .strength, 30)
        let offered = ExtraPlan.duplicates(on: monday, extras: [plannedRun], main: nil, workouts: [squash, weights],
                                           marked: [], calendar: calendar)
        #expect(offered.isEmpty)
    }

    @Test func decisionsAreSaved() {
        let defaults = UserDefaults(suiteName: "Duplicates-\(UUID().uuidString)")!
        var decisions = WorkoutDecisions()
        decisions.kept.insert("a")
        decisions.replaced["b"] = .main(monday)
        decisions.save(defaults)
        #expect(WorkoutDecisions.load(defaults) == decisions)
    }
}
