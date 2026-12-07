import Foundation
import Testing
@testable import Larder

/// LARD-92: the plan built from preferences, days changed by hand, and rebuilding.
@Suite struct TrainingPreferencesTests {
    private let calendar = TrainingPlanner.calendar
    private var monday: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 7))! }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: monday)! }

    @Test func theUsualPreferencesGiveTheUsualWeek() {
        for sessions in TrainingPlanner.sessionChoices {
            #expect(TrainingPlanner.template(TrainingPreferences(sessions: sessions)) == TrainingPlanner.template(sessions: sessions))
        }
    }

    @Test(arguments: [
        Set([0, 2, 4]), Set([1, 3, 5, 6]), Set([5, 6]), Set([0, 1]), Set([0]), Set([0, 1, 2, 3, 4]), Set([2, 3, 4, 5, 6]),
    ])
    func sessionsOnlyGoOnChosenDaysAndHardDaysStayApart(days: Set<Int>) {
        for sessions in TrainingPlanner.sessionChoices {
            for hiit in [true, false] {
                let week = TrainingPlanner.template(TrainingPreferences(sessions: sessions, days: days, includesHIIT: hiit))
                #expect(week.count == 7)
                for (index, kind) in week.enumerated() where !kind.isRest { #expect(days.contains(index)) }
                #expect(!TrainingPlanner.hasBackToBackHardDays(week + [week[0]]))
                #expect(week.contains(.rest))
                #expect(week.filter { !$0.isRest }.count <= sessions)
                if !hiit { #expect(!week.contains(.hiit)) }
                // Strength comes first: there's always some when a day is free.
                #expect(week.contains(.strengthA))
            }
        }
    }

    @Test func threeWeekdaysKeepBothStrengthSessions() {
        let week = TrainingPlanner.template(TrainingPreferences(sessions: 3, days: [0, 2, 4]))
        #expect(week.filter { $0 == .strengthA || $0 == .strengthB }.count == 2)
        #expect(week.filter { !$0.isRest }.count == 3)
    }

    @Test func noHIITSwapsItForAWalk() {
        let week = TrainingPlanner.template(TrainingPreferences(sessions: 5, includesHIIT: false))
        #expect(!week.contains(.hiit))
        #expect(week.filter { !$0.isRest }.count == 5)
        #expect(week.filter { $0 == .walk }.count == 2)
    }

    @Test func preferencesRoundTripThroughTheStoreText() {
        let preferences = TrainingPreferences(sessions: 4, days: [1, 3, 6], includesHIIT: false)
        #expect(TrainingPreferences.days(from: preferences.daysText) == [1, 3, 6])
        #expect(TrainingPreferences.days(from: "") == Set(0...6))
    }

    @Test func aChangedDayWinsAndMissedSessionsDontMoveOntoAChosenRestDay() {
        // Monday's strength was missed; Thursday is the usual rest day, but the person chose rest
        // on it, so strength can only go to a later free rest day.
        let setup = TrainingSetup(preferences: .standard, changes: [day(3): .rest, day(1): .hiit])
        let week = setup.week(containing: monday)
        #expect(week[1].kind == .hiit && week[1].isChanged)
        let adjusted = setup.adjustedWeek(containing: monday, workouts: [], marked: [], today: day(2))
        #expect(adjusted[3].kind == .rest)
        #expect(adjusted[3].movedFrom == nil)
    }

    @Test func pastDaysCantBeChangedAndBackToBackIsFlagged() {
        #expect(SessionChoice.canChange(day(2), now: day(2)))
        #expect(!SessionChoice.canChange(day(1), now: day(2)))
        #expect(SessionChoice.isBackToBack(.hiit, before: .strengthA, after: .rest))
        #expect(!SessionChoice.isBackToBack(.walk, before: .strengthA, after: .strengthB))
    }

    @Test func theWeekLineAndRebuildWording() {
        #expect(FitnessText.weekLine(TrainingPlanner.template(sessions: 3)) == "Mon Strength A · Wed Brisk walk · Fri Strength B")
        #expect(FitnessText.weekLine(Array(repeating: .rest, count: 7)) == "Rest all week")
        #expect(FitnessText.rebuildMessage(changesAhead: 2).hasSuffix("2 days you changed will go back to the plan."))
        #expect(!FitnessText.rebuildMessage(changesAhead: 0).contains("changed"))
    }

    @Test func workoutsDoneCountsTheChangedWeek() {
        // Every day changed to rest: nothing was planned, so nothing counts as missed.
        let changes = Dictionary(uniqueKeysWithValues: (0..<7).map { (day($0), SessionKind.rest) })
        let result = ProgressStats.workoutsDone(planStart: monday, setup: TrainingSetup(changes: changes), workouts: [],
                                                marked: [], now: day(6), calendar: calendar)
        #expect(result.of == 0)
    }
}

/// Rebuilding applies from the day it's saved, not to past days.
@Suite struct TrainingHistoryTests {
    private let calendar = TrainingPlanner.calendar
    private var monday: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 7))! }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: monday)! }

    @Test func newSettingsStartOnTheDayTheyAreSaved() {
        let setup = TrainingSetup(history: [
            .init(from: day(-30), preferences: .standard),
            .init(from: day(3), preferences: TrainingPreferences(sessions: 3, days: [0, 2, 4])),
        ])
        let week = setup.week(containing: monday)
        // Monday to Wednesday keep the usual week.
        #expect(week[0].kind == .strengthA)
        #expect(week[1].kind == .walk)
        #expect(week[2].kind == .hiit)
        // From Thursday, the new settings: Friday strength B, weekend rest.
        #expect(week[3].kind == .rest)
        #expect(week[4].kind == .strengthB)
        #expect(week[5].kind == .rest && week[6].kind == .rest)
        // Last week is untouched.
        #expect(setup.week(containing: day(-7)).map(\.kind) == TrainingPlanner.template(sessions: 5))
        #expect(setup.preferences.sessions == 3)
    }

    @Test func aMidWeekChangeNeverPutsHardDaysTogether() {
        // Old week has HIIT on Wednesday; new settings put strength on Thursday.
        let setup = TrainingSetup(history: [
            .init(from: day(-30), preferences: .standard),
            .init(from: day(3), preferences: TrainingPreferences(sessions: 3, days: [3])),
        ])
        let week = setup.week(containing: monday).map(\.kind)
        #expect(!TrainingPlanner.hasBackToBackHardDays(week))
    }

    @Test func beforeTheFirstRecordTheFirstSettingsApply() {
        let setup = TrainingSetup(history: [.init(from: day(0), preferences: TrainingPreferences(sessions: 3))])
        #expect(setup.week(containing: day(-14)).map(\.kind) == TrainingPlanner.template(sessions: 3))
    }
}
