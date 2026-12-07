import Foundation
import Synchronization
import SwiftData
import Testing
@testable import Larder

/// LARD-109: water logging, pace and nudges, and the Apple Health write.
@MainActor
@Suite struct WaterTests {
    private var london: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }

    private func time(_ hour: Int, _ minute: Int = 0, day: Int = 7) -> Date {
        london.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test func totalsCountOnlyTodayAndUndoTakesTheLastOff() throws {
        let container = try PrivateStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let entries = [WaterEntry(ml: 300, loggedAt: time(23, 30, day: 6)), WaterEntry(ml: 250, loggedAt: time(8)),
                       WaterEntry(ml: 500, loggedAt: time(12)), WaterEntry(ml: 250, loggedAt: time(23, 59))]
        entries.forEach(context.insert)
        try context.save()
        var all = try context.fetch(FetchDescriptor<WaterEntry>(sortBy: [SortDescriptor(\.loggedAt)]))
        #expect(WaterPlan.total(all, on: time(9), calendar: london) == 1_000)
        context.delete(all.last!)
        try context.save()
        all = try context.fetch(FetchDescriptor<WaterEntry>())
        #expect(WaterPlan.total(all, on: time(9), calendar: london) == 750)
        #expect(WaterPlan.fraction(total: 750, target: 2_000) == 0.375)
        #expect(WaterPlan.fraction(total: 3_000, target: 2_000) == 1)
    }

    @Test func paceRunsFromSevenToNine() {
        #expect(WaterPlan.expected(by: time(6), target: 2_000, calendar: london) == 0)
        #expect(WaterPlan.expected(by: time(14), target: 2_000, calendar: london) == 1_000)
        #expect(WaterPlan.expected(by: time(22), target: 2_000, calendar: london) == 2_000)
        #expect(WaterPlan.isBehind(total: 500, target: 2_000, now: time(14), calendar: london))
        // A glass short isn't "behind".
        #expect(!WaterPlan.isBehind(total: 800, target: 2_000, now: time(14), calendar: london))
        #expect(!WaterPlan.isBehind(total: 2_000, target: 2_000, now: time(22), calendar: london))
    }

    @Test func nudgesAreLimitedAndSpacedOut() {
        var log = NudgeLog()
        #expect(WaterPlan.showsNudge(total: 0, target: 2_000, now: time(12), log: log, calendar: london))
        log = log.adding(time(12), calendar: london)
        #expect(!WaterPlan.showsNudge(total: 0, target: 2_000, now: time(13), log: log, calendar: london))
        #expect(WaterPlan.showsNudge(total: 0, target: 2_000, now: time(14, 1), log: log, calendar: london))
        log = log.adding(time(14, 1), calendar: london).adding(time(16, 5), calendar: london)
        #expect(!WaterPlan.showsNudge(total: 0, target: 2_000, now: time(19), log: log, calendar: london))
        // A new day starts afresh, and yesterday's are dropped.
        #expect(WaterPlan.showsNudge(total: 0, target: 2_000, now: time(12, day: 8), log: log, calendar: london))
        #expect(log.adding(time(12, day: 8), calendar: london).times.count == 1)
        #expect(GuardrailWording.avoidedWords(in: WaterPlan.nudgeText(total: 500, target: 2_000)).isEmpty)
    }

    @Test func remindersOnlyInTheWakingDay() {
        #expect(WaterReminder.shouldSchedule(total: 0, target: 2_000, at: time(15), log: .init(), calendar: london))
        #expect(!WaterReminder.shouldSchedule(total: 0, target: 2_000, at: time(21, 30), log: .init(), calendar: london))
        #expect(!WaterReminder.shouldSchedule(total: 2_000, target: 2_000, at: time(15), log: .init(), calendar: london))
    }

    @Test func targetStaysInRange() {
        #expect(WaterPlan.clampTarget(200) == 1_000)
        #expect(WaterPlan.clampTarget(2_500) == 2_500)
        #expect(WaterPlan.clampTarget(9_000) == 5_000)
    }

    @Test func waterIsWrittenToHealthAndRemovedOnUndo() async {
        let source = RecordingHealth()
        let model = HealthModel(source: source)
        let entry = WaterEntry(ml: 500, loggedAt: time(10))
        #expect(await model.save(entry))
        await model.removeWater(healthID: entry.healthID)
        #expect(source.log.withLock { $0 } == ["save \(entry.healthID) 500", "delete \(entry.healthID)"])
    }
}

private final class RecordingHealth: HealthSource {
    let log = Mutex<[String]>([])
    var isAvailable: Bool { true }
    func needsRequest() async -> Bool { false }
    func requestAccess() async {}
    func snapshot() async -> HealthSnapshot { HealthSnapshot() }
    func saveFood(id: String, name: String, nutrition: Nutrition, date: Date) async -> Bool { true }
    func deleteFood(id: String) async {}
    func saveWater(id: String, ml: Int, date: Date) async -> Bool {
        log.withLock { $0.append("save \(id) \(ml)") }
        return true
    }
    func deleteWater(id: String) async { log.withLock { $0.append("delete \(id)") } }
}
