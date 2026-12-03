import Foundation
import Testing
@testable import Larder

/// LARD-82: times found in recipe steps, and the timers they start.
@MainActor
@Suite struct StepTimerTests {
    @Test(arguments: [
        ("Simmer for 10 minutes.", 600, nil),
        ("Fry for 1 min each side", 60, nil),
        ("Bake 25-30 min until golden.", 1500, 1800),
        ("Roast for 25 to 30 minutes", 1500, 1800),
        ("Cook 3–4 mins", 180, 240),
        ("Leave for 2 hours", 7200, nil),
        ("Braise for 1 1/2 hours", 5400, nil),
        ("Braise for 1½ hrs", 5400, nil),
        ("Slow cook 1.5 hours", 5400, nil),
        ("Prove for 1 hour 30 minutes", 5400, nil),
        ("Prove for 1 hour and 15 mins", 4500, nil),
        ("Rest for half an hour", 1800, nil),
        ("Chill for an hour", 3600, nil),
        ("Stir for 30 seconds", 30, nil),
        ("Give it a 5-minute rest", 300, nil),
    ] as [(String, Int, Int?)])
    func parses(step: String, seconds: Int, upper: Int?) {
        #expect(StepDurations.find(in: step) == [StepDuration(seconds: seconds, upperSeconds: upper)])
    }

    @Test func ignoresNumbersThatAreNotTimes() {
        #expect(StepDurations.find(in: "Heat the oven to 200C and add 2 eggs to the 20cm tin.").isEmpty)
    }

    @Test func findsEveryTimeInAStep() {
        #expect(StepDurations.find(in: "Fry 5 minutes, then simmer 20 minutes.").map(\.seconds) == [300, 1200])
    }

    @Test func labelsShowTheRange() {
        #expect(StepDuration(seconds: 1500, upperSeconds: 1800).label == "25–30 min")
        #expect(StepDuration(seconds: 5400).label == "1 hr 30 min")
        #expect(CookTimer.clock(245) == "4:05")
        #expect(CookTimer.clock(3720) == "1:02:00")
    }

    // MARK: Timers

    final class Notes: TimerNotifying {
        var pending: [UUID: TimeInterval] = [:]
        func allowed() async -> Bool { true }
        func schedule(id: UUID, title: String, after: TimeInterval) { pending[id] = after }
        func cancel(id: UUID) { pending[id] = nil }
    }

    final class Clock { var now = Date(timeIntervalSince1970: 1_000_000); var chimes = 0 }

    private func make(_ notes: Notes, _ clock: Clock, suite: String = "StepTimerTests-\(UUID().uuidString)") -> CookTimers {
        CookTimers(notifier: notes, defaults: UserDefaults(suiteName: suite)!,
                   now: { clock.now }, onFinish: { clock.chimes += 1 })
    }

    @Test func severalTimersRunAtOnceEachWithANotification() {
        let notes = Notes(), clock = Clock()
        let timers = make(notes, clock)
        let pie = timers.start(recipe: "Pie", step: 2, seconds: 600)
        let rice = timers.start(recipe: "Rice", step: 1, seconds: 900)
        #expect(timers.timers.count == 2)
        #expect(notes.pending == [pie.id: 600, rice.id: 900])
    }

    @Test func pauseResumeAddAndCancelKeepTheNotificationRight() throws {
        let notes = Notes(), clock = Clock()
        let timers = make(notes, clock)
        let id = timers.start(recipe: "Pie", step: 2, seconds: 600).id
        clock.now += 100
        timers.pause(id)
        #expect(notes.pending[id] == nil)
        clock.now += 1000
        #expect(try #require(timers.timers.first).remaining(at: clock.now) == 500)
        timers.resume(id)
        #expect(notes.pending[id] == 500)
        timers.addMinute(id)
        #expect(notes.pending[id] == 560)
        timers.cancel(id)
        #expect(notes.pending.isEmpty)
        #expect(timers.timers.isEmpty)
    }

    @Test func chimesOnceWhenATimerFinishes() {
        let notes = Notes(), clock = Clock()
        let timers = make(notes, clock)
        timers.start(recipe: "Pie", step: 1, seconds: 60)
        timers.checkFinished()
        #expect(clock.chimes == 0)
        clock.now += 60
        timers.checkFinished()
        timers.checkFinished()
        #expect(clock.chimes == 1)
    }

    @Test func timersSurviveARelaunchWithoutChimingAgain() {
        let notes = Notes(), clock = Clock()
        let suite = "StepTimerTests-\(UUID().uuidString)"
        make(notes, clock, suite: suite).start(recipe: "Pie", step: 1, seconds: 60)
        clock.now += 600
        let again = make(notes, clock, suite: suite)
        again.checkFinished()
        #expect(again.timers.count == 1)
        #expect(clock.chimes == 0)
    }
}
