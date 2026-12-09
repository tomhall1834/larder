import Foundation

/// The last 7 days against the calorie target, for the Week tab (Tommy, 09/12). Neutral words only
/// (guardrails, rule 4): "within" and "above", never a warning colour, a judgement or a streak.
/// Pure, so it's tested.
enum TargetDays {
    enum Result: Equatable, Sendable {
        case within, above, notLogged
    }

    struct Day: Equatable, Identifiable, Sendable {
        var date: Date
        var eaten: Int
        var target: Int
        var result: Result
        var id: Date { date }
    }

    /// The 7 whole days before today, oldest first. Today's still going, so it isn't counted.
    static func days(before today: Date = .now, calendar: Calendar = .current) -> [Date] {
        let start = calendar.startOfDay(for: today)
        return (1...7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: start) }
    }

    /// Each day's total against its target. A day with nothing logged is "not logged", not 0 kcal.
    static func summary(entries: [FoodLogEntry], days: [Date], target: (Date) -> Int?,
                        calendar: Calendar = .current) -> [Day] {
        days.compactMap { date in
            guard let target = target(date), target > 0 else { return nil }
            let logged = FoodLogDay.entries(entries, on: date, calendar: calendar)
            let eaten = logged.reduce(0) { $0 + $1.kcal }
            let result: Result = logged.isEmpty ? .notLogged : (eaten <= target ? .within : .above)
            return Day(date: date, eaten: eaten, target: target, result: result)
        }
    }

    /// "5 within target · 1 above · 1 not logged", leaving out what's 0.
    static func line(_ days: [Day]) -> String {
        let within = days.filter { $0.result == .within }.count
        let above = days.filter { $0.result == .above }.count
        let missing = days.filter { $0.result == .notLogged }.count
        var parts: [String] = []
        if within > 0 { parts.append("\(within) within target") }
        if above > 0 { parts.append("\(above) above") }
        if missing > 0 { parts.append("\(missing) not logged") }
        return parts.isEmpty ? "Nothing logged yet" : parts.joined(separator: " · ")
    }

    /// The goal in force on a day: the newest one saved by the end of it, else the oldest.
    static func goal<Goal>(on day: Date, goals: [Goal], createdAt: (Goal) -> Date,
                           calendar: Calendar = .current) -> Goal? {
        let end = FoodLogDay.range(for: day, calendar: calendar).upperBound
        let sorted = goals.sorted { createdAt($0) < createdAt($1) }
        return sorted.last { createdAt($0) < end } ?? sorted.first
    }
}
