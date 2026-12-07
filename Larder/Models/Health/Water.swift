import Foundation
import SwiftData

/// A drink of water (LARD-109). Private, like food logs. Written to Apple Health as dietary water.
/// Every property is defaulted and there are no unique constraints, so CloudKit can mirror it.
@Model
final class WaterEntry {
    var loggedAt: Date = Date.now
    var ml: Int = 0
    /// Ties the entry to its Apple Health sample, so undo removes it there too.
    var healthID: String = UUID().uuidString

    init(ml: Int, loggedAt: Date = .now) {
        self.ml = ml
        self.loggedAt = loggedAt
    }
}

/// Water against the day's target, and whether a gentle nudge is due. Pure, so it's tested.
enum WaterPlan {
    /// About 8 glasses: the NHS suggests 6 to 8 glasses of fluid a day. Changeable in the app.
    static let defaultTargetMl = 2_000
    static let targetRange = 1_000...5_000
    static let quickAmounts = [250, 500]
    static let maxSingleMl = 2_000
    /// The waking day the target is spread over.
    static let dayStartHour = 7
    static let dayEndHour = 21
    /// How far behind pace before a nudge, so a glass's difference doesn't count.
    static let behindMarginMl = 250
    /// At most this many nudges a day, at least this far apart.
    static let maxNudgesPerDay = 3
    static let nudgeGap: TimeInterval = 2 * 3600

    static func total(_ entries: [WaterEntry], on day: Date, calendar: Calendar = .current) -> Int {
        let range = FoodLogDay.range(for: day, calendar: calendar)
        return entries.filter { range.contains($0.loggedAt) }.reduce(0) { $0 + $1.ml }
    }

    static func fraction(total: Int, target: Int) -> Double {
        guard target > 0 else { return 0 }
        return min(1, max(0, Double(total) / Double(target)))
    }

    /// How much "on pace" means by now: nothing before 07:00, the whole target by 21:00, evenly between.
    static func expected(by now: Date, target: Int, calendar: Calendar = .current) -> Int {
        let start = calendar.startOfDay(for: now)
        guard let from = calendar.date(byAdding: .hour, value: dayStartHour, to: start),
              let to = calendar.date(byAdding: .hour, value: dayEndHour, to: start) else { return 0 }
        let part = min(1, max(0, now.timeIntervalSince(from) / to.timeIntervalSince(from)))
        return Int((Double(target) * part).rounded())
    }

    static func isBehind(total: Int, target: Int, now: Date, calendar: Calendar = .current) -> Bool {
        total < target && expected(by: now, target: target, calendar: calendar) - total >= behindMarginMl
    }

    /// Whether the nudge card shows: behind pace, under the day's limit, and not dismissed recently.
    static func showsNudge(total: Int, target: Int, now: Date, log: NudgeLog, calendar: Calendar = .current) -> Bool {
        guard isBehind(total: total, target: target, now: now, calendar: calendar) else { return false }
        let today = log.today(now, calendar: calendar)
        guard today.count < maxNudgesPerDay else { return false }
        if let last = today.last, now.timeIntervalSince(last) < nudgeGap { return false }
        return true
    }

    static func clampTarget(_ ml: Int) -> Int { min(max(ml, targetRange.lowerBound), targetRange.upperBound) }

    /// Gentle wording, no judgement (guardrails, rule 4).
    static func nudgeText(total: Int, target: Int) -> String {
        "You've had \(total.formatted()) ml of \(target.formatted()) so far. A glass of water now keeps you on track."
    }
}

/// When nudges were dismissed (or sent as a notification), kept on this phone.
struct NudgeLog: Codable, Equatable, Sendable {
    var times: [Date] = []

    static let defaultsKey = "water.nudges"

    func today(_ now: Date, calendar: Calendar = .current) -> [Date] {
        times.filter { calendar.isDate($0, inSameDayAs: now) }.sorted()
    }

    /// Records one, keeping only today's.
    func adding(_ date: Date, calendar: Calendar = .current) -> NudgeLog {
        NudgeLog(times: today(date, calendar: calendar) + [date])
    }

    static func decode(_ data: Data) -> NudgeLog { (try? JSONDecoder().decode(NudgeLog.self, from: data)) ?? .init() }
    var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
}
