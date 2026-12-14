import Foundation

/// One day on the energy chart (Tommy, 14/12): what was eaten against two lines, maintain (what you
/// burned, so eating this keeps weight steady) and the target (maintain less the daily gap for the
/// chosen rate, never below the safe minimum). With Watch data, the part of the target that the
/// day's exercise added shows as a strip between the no-exercise target and the target. Pure, so it's tested.
struct EnergyDay: Equatable, Identifiable, Sendable {
    var date: Date
    var eaten: Int
    var maintain: Int
    var target: Int
    /// The target from resting burn alone; nil without the Watch's numbers for the day.
    var noExerciseTarget: Int?
    var logged: Bool
    var isToday: Bool
    var aim: Int
    var kgPerWeek: Double
    var id: Date { date }

    init(date: Date, balance: EnergyBalance, logged: Bool, isToday: Bool) {
        self.date = date
        eaten = balance.eatenKcal
        maintain = balance.burnedKcal
        target = max(balance.floorKcal, balance.burnedKcal - balance.aimKcal)
        noExerciseTarget = balance.activeKcal.map { _ in max(balance.floorKcal, balance.restingKcal - balance.aimKcal) }
        self.logged = logged
        self.isToday = isToday
        aim = balance.aimKcal
        kgPerWeek = balance.kgPerWeek
    }

    /// What exercise has added to the target.
    var exerciseAdded: Int { noExerciseTarget.map { max(0, target - $0) } ?? 0 }

    /// The line above the chart, in plain words.
    var headline: String {
        if isToday && !logged { return "\(target.formatted()) to eat to hit your target" }
        if !logged { return "Nothing logged" }
        if eaten < target {
            return isToday ? "\((target - eaten).formatted()) left to eat to hit your target"
                           : "On target, \((target - eaten).formatted()) under it"
        }
        if eaten == target { return "On target" }
        if eaten <= maintain {
            return aim > 0 ? "\((eaten - target).formatted()) above target, still under maintain"
                           : "\((eaten - target).formatted()) above keeping steady"
        }
        return "\((eaten - maintain).formatted()) above maintain"
    }

    /// "For 0.5 kg a week · exercise has added 350 to your target".
    var subline: String {
        var parts: [String] = []
        if kgPerWeek > 0 { parts.append("For \(kgPerWeek.formatted()) kg a week") } else { parts.append("Keeping steady") }
        if exerciseAdded > 0 {
            parts.append("exercise \(isToday ? "has added" : "added") \(exerciseAdded.formatted()) to your target")
        }
        return parts.joined(separator: " · ")
    }
}

/// The last few days on one chart, with the same lines as a day, set at the days' averages.
struct EnergyWeek: Equatable, Sendable {
    var days: [EnergyDay]

    /// Whole days with something logged: what the averages and the headline count.
    var counted: [EnergyDay] { days.filter { $0.logged && !$0.isToday } }
    private var lineDays: [EnergyDay] { counted.isEmpty ? days : counted }

    var maintain: Int { Self.mean(lineDays.map(\.maintain)) }
    var target: Int { Self.mean(lineDays.map(\.target)) }
    var noExerciseTarget: Int? {
        let values = lineDays.compactMap(\.noExerciseTarget)
        return values.isEmpty ? nil : Self.mean(values)
    }

    /// Average under maintain a day (negative: over).
    var averageUnder: Int? {
        counted.isEmpty ? nil : Self.mean(counted.map { $0.maintain - $0.eaten })
    }

    var headline: String {
        guard let under = averageUnder else { return "Nothing logged yet" }
        if under == 0 { return "Average right on maintain" }
        return under > 0 ? "Average \(under.formatted()) under maintain a day"
                         : "Average \((-under).formatted()) over maintain a day"
    }

    /// "About 0.5 kg a week", from the average gap.
    var subline: String? {
        guard let under = averageUnder, under > 0 else { return nil }
        let kg = (Double(under) * 7 / CalorieTarget.kcalPerKg * 10).rounded() / 10
        guard kg >= 0.1 else { return "About steady" }
        return "About \(kg.formatted()) kg a week"
    }

    private static func mean(_ values: [Int]) -> Int {
        values.isEmpty ? 0 : Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
    }
}
