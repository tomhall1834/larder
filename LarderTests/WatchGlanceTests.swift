import Foundation
import Testing
@testable import Larder

struct WatchGlanceTests {
    var calendar: Calendar { TrainingPlanner.calendar }
    /// Monday 30 November 2026 is week start; Tuesday 1 December is a walk day in the 5-session plan.
    var tuesday: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10))! }
    var planStart: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 16))! }

    func glance(now: Date? = nil, target: Int? = 1890, eaten: Int = 490, sessions: Int? = 5,
                marked: Set<Date> = [], workouts: [WorkoutRecord] = []) -> WatchGlance {
        WatchGlance.make(now: now ?? tuesday, targetKcal: target, eatenKcal: eaten,
                         planStart: sessions == nil ? nil : planStart, setup: sessions.map { TrainingSetup(sessions: $0) },
                         marked: marked, workouts: workouts, calendar: calendar)
    }

    @Test func caloriesLeftAndTodaysSession() {
        let g = glance()
        #expect(g.remainingKcal == 1400)
        #expect(g.calorieText == "1,400 kcal left")
        #expect(g.session == .walk)
        #expect(g.status == .toDo)
        #expect(g.week == 3)
        #expect(g.canStartOnWatch)
    }

    @Test func aboveTargetIsNeutral() {
        let g = glance(eaten: 2010)
        #expect(g.calorieText == "120 above target")
        #expect(g.ringFraction == 1)
    }

    @Test func noGoalOrPlanYet() {
        let g = glance(target: nil, sessions: nil)
        #expect(g.remainingKcal == nil)
        #expect(g.calorieText == nil)
        #expect(g.session == nil)
        #expect(!g.canStartOnWatch)
    }

    @Test func markedOrRecordedCountsAsDone() {
        let start = calendar.startOfDay(for: tuesday)
        #expect(glance(marked: [start]).status == .done)
        let walk = WorkoutRecord(start: tuesday, minutes: 40, activity: .walk)
        #expect(glance(workouts: [walk]).status == .done)
    }

    @Test func fitnessPlusDaysStartOnTheIPhone() {
        let wednesday = calendar.date(byAdding: .day, value: 1, to: tuesday)!
        let g = glance(now: wednesday, marked: [calendar.startOfDay(for: calendar.date(byAdding: .day, value: -1, to: tuesday)!), calendar.startOfDay(for: tuesday)])
        #expect(g.session == .hiit)
        #expect(!g.canStartOnWatch)
    }

    @Test func restDaysHaveNothingToStart() {
        let thursday = calendar.date(byAdding: .day, value: 2, to: tuesday)!
        let monday = calendar.date(byAdding: .day, value: -1, to: tuesday)!
        let marked = Set([monday, tuesday, calendar.date(byAdding: .day, value: 1, to: tuesday)!].map { calendar.startOfDay(for: $0) })
        let g = glance(now: thursday, marked: marked)
        #expect(g.status == .rest)
        #expect(!g.canStartOnWatch)
    }

    @Test func yesterdaysGlanceIsStale() {
        let g = glance()
        #expect(g.isCurrent(now: tuesday.addingTimeInterval(3600), calendar: calendar))
        #expect(!g.isCurrent(now: calendar.date(byAdding: .day, value: 1, to: tuesday)!, calendar: calendar))
    }

    @Test func survivesTheTripToTheWatch() throws {
        let g = glance()
        let data = try #require(WatchMessage.encode(g))
        #expect(WatchMessage.decode(WatchGlance.self, from: data) == g)
        #expect(WatchMessage.decode(WatchGlance.self, from: "not data") == nil)
        let mark = WatchMark(day: g.day, session: .walk)
        #expect(WatchMessage.decode(WatchMark.self, from: WatchMessage.encode(mark)) == mark)
    }
}
