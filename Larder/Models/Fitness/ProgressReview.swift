import Foundation

/// A week's average weight. `kg` is nil for a week with no weigh-ins.
struct WeekAverage: Equatable, Identifiable, Sendable {
    var weekStart: Date
    var kg: Double?
    var id: Date { weekStart }
}

extension WeightTrend {
    /// The last `weeks` Monday-to-Sunday weeks, oldest first (guardrails: weekly averages, not daily swings).
    static func weeklyAverages(_ samples: [WeightSample], weeks: Int = 8, now: Date = .now,
                               calendar: Calendar = TrainingPlanner.calendar) -> [WeekAverage] {
        let thisWeek = TrainingPlanner.weekStart(for: now, calendar: calendar)
        return (0..<weeks).reversed().compactMap { back -> WeekAverage? in
            guard let start = calendar.date(byAdding: .weekOfYear, value: -back, to: thisWeek),
                  let end = calendar.date(byAdding: .day, value: 7, to: start) else { return nil }
            let inWeek = samples.filter { $0.date >= start && $0.date < end }.map(\.kg)
            let kg = inWeek.isEmpty ? nil : ((inWeek.reduce(0, +) / Double(inWeek.count)) * 10).rounded() / 10
            return WeekAverage(weekStart: start, kg: kg)
        }
    }

    /// kg lost a week between the first and last weeks that have weigh-ins. Positive is a loss.
    static func lossPerWeek(_ weeks: [WeekAverage]) -> Double? {
        let known = weeks.enumerated().compactMap { index, week in week.kg.map { (index, $0) } }
        guard let first = known.first, let last = known.last, last.0 - first.0 >= 2 else { return nil }
        return ((first.1 - last.1) / Double(last.0 - first.0) * 100).rounded() / 100
    }
}

/// The two-weekly check-in (guardrails, rule 3): compare the weekly-average trend with the plan and
/// suggest a small change. Same guardrails as Goal setup. Pure, so it's tested (LarderTests/ProgressTests).
enum Recalibration {
    struct CheckIn: Equatable, Sendable {
        enum Outcome: Equatable, Sendable { case keep, lower, raise, notEnoughData }
        var outcome: Outcome
        var suggestedKcal: Int
        var actualKgPerWeek: Double?
        var plannedKgPerWeek: Double
        var message: String
        var isChange: Bool { outcome == .lower || outcome == .raise }
    }

    static let stepKcal = 100
    /// How far from the plan counts as off track, kg a week.
    static let tolerance = 0.2
    static let reviewDays = 14

    static func plannedKgPerWeek(targetKcal: Int, maintenanceKcal: Int) -> Double {
        max(0, Double(maintenanceKcal - targetKcal) * 7 / CalorieTarget.kcalPerKg)
    }

    /// `weeks` comes from `WeightTrend.weeklyAverages`, oldest first; the last three weeks are compared.
    static func review(targetKcal: Int, maintenanceKcal: Int, sex: BiologicalSex,
                       weeks: [WeekAverage]) -> CheckIn {
        let planned = (plannedKgPerWeek(targetKcal: targetKcal, maintenanceKcal: maintenanceKcal) * 100).rounded() / 100
        let floor = CalorieTarget.floor(for: sex)
        let current = max(targetKcal, floor)
        guard let actual = WeightTrend.lossPerWeek(Array(weeks.suffix(3))) else {
            return CheckIn(outcome: .notEnoughData, suggestedKcal: current, actualKgPerWeek: nil, plannedKgPerWeek: planned,
                           message: "Two-week check-in: not enough weigh-ins yet to compare, so your target stays the same.")
        }
        let comparison = "\(text(actual)) kg a week against a plan of \(text(planned))"

        if actual > CalorieTarget.maximumKgPerWeek || actual > planned + tolerance {
            let raised = current + stepKcal
            return CheckIn(outcome: .raise, suggestedKcal: raised, actualKgPerWeek: actual, plannedKgPerWeek: planned,
                           message: "Two-week check-in: you're losing faster than planned (\(comparison)). A slower pace is easier to keep up, so Larder suggests \(raised.formatted()) kcal, \(stepKcal) more.")
        }
        if actual < planned - tolerance {
            let lowered = current - stepKcal
            // Slower than planned usually means maintenance was overestimated, so a step down is fine,
            // but never below the floor or to a paper rate over 1 kg a week (guardrails 1 and 2).
            if lowered < floor || plannedKgPerWeek(targetKcal: lowered, maintenanceKcal: maintenanceKcal) > CalorieTarget.maximumKgPerWeek {
                return CheckIn(outcome: .keep, suggestedKcal: current, actualKgPerWeek: actual, plannedKgPerWeek: planned,
                               message: "Two-week check-in: progress is slower than planned (\(comparison)). Your target is already as low as Larder sets it, so it stays the same. Weekly averages can take a while to move.")
            }
            return CheckIn(outcome: .lower, suggestedKcal: lowered, actualKgPerWeek: actual, plannedKgPerWeek: planned,
                           message: "Two-week check-in: progress is a little slower than planned (\(comparison)). Larder suggests \(lowered.formatted()) kcal, \(stepKcal) less.")
        }
        return CheckIn(outcome: .keep, suggestedKcal: current, actualKgPerWeek: actual, plannedKgPerWeek: planned,
                       message: "Two-week check-in: your target stays the same. Progress matches the plan.")
    }

    private static func text(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }
}

/// The numbers under the Progress chart. Pure, so it's tested.
enum ProgressStats {
    /// Days with something logged, out of the days in the period (not a streak: gaps don't reset anything).
    static func daysLogged(_ dates: [Date], from start: Date, to end: Date, calendar: Calendar = .current) -> (logged: Int, of: Int) {
        let first = calendar.startOfDay(for: start), last = calendar.startOfDay(for: end)
        let total = (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1
        let days = Set(dates.filter { $0 >= first && calendar.startOfDay(for: $0) <= last }.map { calendar.startOfDay(for: $0) })
        return (days.count, max(total, 0))
    }

    /// Average intake on logged days compared with the target, as a whole percentage (e.g. −3).
    static func intakeVsTarget(_ entries: [(date: Date, kcal: Int)], targetKcal: Int, calendar: Calendar = .current) -> Int? {
        guard targetKcal > 0 else { return nil }
        let byDay = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.date) }.mapValues { $0.reduce(0) { $0 + $1.kcal } }
        guard !byDay.isEmpty else { return nil }
        let average = Double(byDay.values.reduce(0, +)) / Double(byDay.count)
        return Int(((average - Double(targetKcal)) / Double(targetKcal) * 100).rounded())
    }

    /// Weekly average intake on logged days, oldest first.
    static func weeklyIntake(_ entries: [(date: Date, kcal: Int)], weeks: Int = 8, now: Date = .now,
                             calendar: Calendar = TrainingPlanner.calendar) -> [(weekStart: Date, kcal: Int?)] {
        let thisWeek = TrainingPlanner.weekStart(for: now, calendar: calendar)
        return (0..<weeks).reversed().compactMap { back in
            guard let start = calendar.date(byAdding: .weekOfYear, value: -back, to: thisWeek),
                  let end = calendar.date(byAdding: .day, value: 7, to: start) else { return nil }
            let inWeek = entries.filter { $0.date >= start && $0.date < end }
            let days = Dictionary(grouping: inWeek) { calendar.startOfDay(for: $0.date) }.mapValues { $0.reduce(0) { $0 + $1.kcal } }
            let kcal = days.isEmpty ? nil : Int((Double(days.values.reduce(0, +)) / Double(days.count)).rounded())
            return (start, kcal)
        }
    }

    /// Weekly average of daily active energy, oldest first.
    static func weeklyActive(_ days: [DayValue], weeks: Int = 8, now: Date = .now,
                             calendar: Calendar = TrainingPlanner.calendar) -> [(weekStart: Date, kcal: Int?)] {
        let thisWeek = TrainingPlanner.weekStart(for: now, calendar: calendar)
        return (0..<weeks).reversed().compactMap { back in
            guard let start = calendar.date(byAdding: .weekOfYear, value: -back, to: thisWeek),
                  let end = calendar.date(byAdding: .day, value: 7, to: start) else { return nil }
            let values = days.filter { $0.date >= start && $0.date < end && $0.value > 0 }.map(\.value)
            return (start, values.isEmpty ? nil : Int((values.reduce(0, +) / Double(values.count)).rounded()))
        }
    }

    /// Planned sessions done, counting only days that have already started.
    static func workoutsDone(planStart: Date, sessions: Int, workouts: [WorkoutRecord], marked: Set<Date>,
                             now: Date = .now, calendar: Calendar = TrainingPlanner.calendar) -> (done: Int, of: Int) {
        var done = 0, planned = 0
        var week = TrainingPlanner.weekStart(for: planStart, calendar: calendar)
        let start = calendar.startOfDay(for: planStart), today = calendar.startOfDay(for: now)
        while week <= today {
            for day in TrainingPlanner.week(containing: week, sessions: sessions, calendar: calendar)
            where !day.kind.isRest && day.date >= start && day.date <= today {
                planned += 1
                if TrainingPlanner.isDone(day, workouts: workouts, marked: marked, calendar: calendar) { done += 1 }
            }
            guard let next = calendar.date(byAdding: .day, value: 7, to: week) else { break }
            week = next
        }
        return (done, planned)
    }
}

/// Steps for the Train tab's tile, as in the design ("8.4k").
enum StepsText {
    /// Average of days with any steps between `start` (inclusive) and `end` (exclusive).
    static func dailyAverage(_ days: [DayValue], from start: Date, to end: Date) -> Double? {
        let values = days.filter { $0.date >= start && $0.date < end && $0.value > 0 }.map(\.value)
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    static func short(_ steps: Double) -> String {
        guard steps.isFinite, steps > 0 else { return "–" }
        if steps < 1_000 { return "\(Int(steps.rounded()))" }
        let thousands = (steps / 100).rounded() / 10
        return "\(thousands.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "en_GB"))))k"
    }
}

/// A value for one day, e.g. active energy.
struct DayValue: Equatable, Sendable {
    var date: Date
    var value: Double
}
