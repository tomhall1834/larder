import Foundation

enum BiologicalSex: String, Codable, CaseIterable, Identifiable, Sendable {
    case female, male, other

    var id: Self { self }
    var title: String {
        switch self {
        case .female: "Female"
        case .male: "Male"
        case .other: "Other"
        }
    }
}

/// The three speeds Goal setup offers (docs/health-guardrails.md, rule 1).
enum WeightLossRate: Double, CaseIterable, Identifiable, Codable, Sendable {
    case steady = 0.25
    case balanced = 0.5
    case faster = 0.75

    var id: Self { self }
    static let recommended = WeightLossRate.balanced

    var title: String {
        switch self {
        case .steady: "Steady · 0.25 kg a week"
        case .balanced: "Balanced · 0.5 kg a week"
        case .faster: "Faster · 0.75 kg a week"
        }
    }

    var subtitle: String {
        switch self {
        case .steady: "Easiest to stick to"
        case .balanced: "A good default for most people"
        case .faster: "Harder. Expect to feel hungrier."
        }
    }
}

/// What the target is worked out from. Comes from Apple Health, or is typed in.
struct BodyProfile: Equatable, Sendable {
    /// The 7-day average, not a single weigh-in (guardrails, rule on weekly averages).
    var weightKg: Double
    var heightCm: Double
    var age: Int
    var sex: BiologicalSex
}

struct CaloriePlan: Equatable, Sendable {
    enum Problem: Error, Equatable, Sendable {
        /// Goal weight would be a BMI under 18.5.
        case goalBelowHealthyWeight(minimumKg: Double)
        case under18
        case outOfRange
    }

    /// Calories a day to stay the same weight, including usual activity.
    var maintenanceKcal: Int
    var targetKcal: Int
    /// True when the target was raised to the minimum floor.
    var floorApplied: Bool
    /// kg a week the target actually aims for (lower than chosen if the floor applied).
    var expectedKgPerWeek: Double
    /// Whole weeks to the goal at that rate, if losing.
    var weeksToGoal: Int?
    /// Goal at or above current weight: the target is to maintain.
    var isMaintaining: Bool
}

/// The daily calorie target. Pure, so it's tested (LarderTests/CalorieTargetTests).
///
/// Maintenance = Mifflin–St Jeor BMR × 1.1 (digesting food) + average daily active energy
/// from Apple Health over the last 4 weeks. With no activity data, BMR × 1.375 (lightly active).
/// Target = maintenance − the chosen rate (7,700 kcal per kg of fat), never below the floor.
enum CalorieTarget {
    /// The lowest daily target Larder will ever set, by sex.
    ///
    /// Source: Harvard Health Publishing, "Calorie counting made easy" (2020): calorie intake
    /// should not fall below 1,200 a day for women or 1,500 a day for men, except under the
    /// supervision of a health professional. NICE (CG189) likewise treats diets under 800 kcal
    /// as needing medical supervision. Confirmed with Tommy on 30 Nov 2026.
    /// For "other" or unknown sex the higher (safer) figure applies.
    static let minimumDailyKcal: (female: Int, male: Int) = (1_200, 1_500)

    /// Never plan faster than this (guardrails, rule 1).
    static let maximumKgPerWeek = 1.0
    static let kcalPerKg = 7_700.0
    /// BMI below this is underweight (NHS).
    static let minimumHealthyBMI = 18.5

    static func floor(for sex: BiologicalSex) -> Int {
        sex == .female ? minimumDailyKcal.female : minimumDailyKcal.male
    }

    /// Any stored target, raised to the floor if it's somehow below it.
    static func safeTarget(_ kcal: Int, sex: BiologicalSex) -> Int { max(kcal, floor(for: sex)) }

    /// Mifflin–St Jeor resting energy.
    static func bmr(_ profile: BodyProfile) -> Double {
        let base = 10 * profile.weightKg + 6.25 * profile.heightCm - 5 * Double(profile.age)
        switch profile.sex {
        case .male: return base + 5
        case .female: return base - 161
        case .other: return base - 78 // halfway between
        }
    }

    static func maintenance(_ profile: BodyProfile, averageActiveKcal: Double?) -> Double {
        let bmr = bmr(profile)
        if let active = averageActiveKcal, active > 0 { return bmr * 1.1 + active }
        return bmr * 1.375
    }

    static func minimumHealthyWeight(heightCm: Double) -> Double {
        let metres = heightCm / 100
        return (minimumHealthyBMI * metres * metres * 10).rounded(.up) / 10
    }

    static func plan(profile: BodyProfile, goalWeightKg: Double, rate: WeightLossRate,
                     averageActiveKcal: Double?) -> Result<CaloriePlan, CaloriePlan.Problem> {
        guard (30...300).contains(profile.weightKg), (120...230).contains(profile.heightCm),
              (30...300).contains(goalWeightKg), profile.age <= 110 else { return .failure(.outOfRange) }
        guard profile.age >= 18 else { return .failure(.under18) }
        let minimumKg = minimumHealthyWeight(heightCm: profile.heightCm)
        guard goalWeightKg >= minimumKg else { return .failure(.goalBelowHealthyWeight(minimumKg: minimumKg)) }

        let maintenance = maintenance(profile, averageActiveKcal: averageActiveKcal)
        let maintenanceKcal = roundTo10(maintenance)
        let floor = floor(for: profile.sex)

        if goalWeightKg >= profile.weightKg - 0.1 {
            return .success(CaloriePlan(maintenanceKcal: maintenanceKcal, targetKcal: max(maintenanceKcal, floor),
                                        floorApplied: maintenanceKcal < floor, expectedKgPerWeek: 0,
                                        weeksToGoal: nil, isMaintaining: true))
        }

        let kgPerWeek = min(rate.rawValue, maximumKgPerWeek)
        let raw = maintenance - kgPerWeek * kcalPerKg / 7
        let floorApplied = raw < Double(floor)
        let target = floorApplied ? floor : roundTo10(raw)
        let expected = max(0, (maintenance - Double(target)) * 7 / kcalPerKg)
        let rounded = (expected * 100).rounded() / 100
        let weeks = rounded > 0 ? Int(((profile.weightKg - goalWeightKg) / rounded).rounded(.up)) : nil
        return .success(CaloriePlan(maintenanceKcal: maintenanceKcal, targetKcal: target, floorApplied: floorApplied,
                                    expectedKgPerWeek: rounded, weeksToGoal: weeks, isMaintaining: false))
    }

    /// Today's target from today's actual burn (Tommy, 07/12, LARD-110): resting energy (BMR × 1.1)
    /// plus the active energy the Watch has recorded today, less the chosen rate of loss. It grows
    /// through the day as activity is recorded. With no Watch data today, the saved target (built on
    /// the 4-week average) is used. Never below the floor, never faster than 1 kg a week.
    static func today(_ goal: TodayGoal, activeKcal: Double?) -> TodayTarget {
        let floor = floor(for: goal.profile.sex)
        let deficit = goal.isMaintaining ? 0 : min(goal.kgPerWeek, maximumKgPerWeek) * kcalPerKg / 7
        let loss = roundTo10(deficit)
        let kg = goal.isMaintaining ? 0 : min(goal.kgPerWeek, maximumKgPerWeek)
        guard let active = activeKcal, active > 0 else {
            return TodayTarget(kcal: max(goal.savedTargetKcal, floor), restingKcal: nil, activeKcal: nil,
                               floorApplied: goal.savedTargetKcal < floor, lossKcal: loss, kgPerWeek: kg,
                               usualKcal: goal.maintenanceKcal > 0 ? goal.maintenanceKcal : nil)
        }
        let resting = bmr(goal.profile) * 1.1
        let raw = resting + active - deficit
        let kcal = max(roundTo10(raw), floor)
        return TodayTarget(kcal: kcal, restingKcal: roundTo10(resting), activeKcal: Int(active.rounded()),
                           floorApplied: roundTo10(raw) < floor, lossKcal: loss, kgPerWeek: kg)
    }

    /// Daily macro targets in grams: 27% of calories from protein, 42% carbs, 31% fat
    /// (the split in the Today design; protein on the high side helps keep muscle while losing weight).
    static func macros(targetKcal: Int) -> MacroGrams {
        let kcal = Double(targetKcal)
        return MacroGrams(protein: Int((kcal * 0.27 / 4).rounded()),
                          carbs: Int((kcal * 0.42 / 4).rounded()),
                          fat: Int((kcal * 0.31 / 9).rounded()))
    }

    static func age(birth: DateComponents, on date: Date = .now, calendar: Calendar = .current) -> Int? {
        guard let born = calendar.date(from: birth) else { return nil }
        return calendar.dateComponents([.year], from: born, to: date).year
    }

    private static func roundTo10(_ value: Double) -> Int { Int((value / 10).rounded()) * 10 }
}

/// What today's target is worked out from: the saved goal.
struct TodayGoal: Equatable, Sendable {
    var profile: BodyProfile
    var kgPerWeek: Double
    var isMaintaining: Bool
    var savedTargetKcal: Int
    /// The saved "usual day", built on the 4-week average activity.
    var maintenanceKcal: Int = 0
}

/// Today's target, and what it's made of, for the Today screen.
struct TodayTarget: Equatable, Sendable {
    var kcal: Int
    /// Set when today's Watch data is used: resting energy (BMR × 1.1).
    var restingKcal: Int?
    /// Active energy recorded today, added to the target.
    var activeKcal: Int?
    var floorApplied: Bool
    /// Taken off for the chosen rate of loss; 0 when keeping weight steady.
    var lossKcal: Int = 0
    var kgPerWeek: Double = 0
    /// With no Watch data today: the saved usual day it starts from.
    var usualKcal: Int? = nil

    var usesToday: Bool { activeKcal != nil }
}

/// Today's sum, line by line, under the ring (Tommy, 07/12): how the target is made, then what's
/// eaten and what's left. Pure, so it's tested.
struct TargetBreakdown: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        var label: String
        /// Signed: what the line adds or takes off.
        var kcal: Int
        var isTotal = false
    }

    var lines: [Line]

    init(_ target: TodayTarget, eaten: Int) {
        var lines: [Line] = []
        if let resting = target.restingKcal, let active = target.activeKcal {
            lines.append(Line(label: "Resting burn", kcal: resting))
            lines.append(Line(label: "Burned today (Watch)", kcal: active))
        } else if let usual = target.usualKcal {
            lines.append(Line(label: "A usual day (no Watch data yet)", kcal: usual))
        }
        if target.lossKcal > 0, !lines.isEmpty {
            lines.append(Line(label: "To lose \(target.kgPerWeek.formatted()) kg a week", kcal: -target.lossKcal))
        }
        let sum = lines.reduce(0) { $0 + $1.kcal }
        if !lines.isEmpty, target.kcal > sum {
            lines.append(Line(label: "Up to the safe minimum", kcal: target.kcal - sum))
        }
        lines.append(Line(label: "Today's target", kcal: target.kcal, isTotal: true))
        lines.append(Line(label: "Eaten", kcal: -eaten))
        let left = target.kcal - eaten
        lines.append(Line(label: left < 0 ? "Above target" : "Left", kcal: abs(left), isTotal: true))
        self.lines = lines
    }

    /// "+900", "−550", "2,850".
    static func text(_ line: Line, isFirst: Bool) -> String {
        if line.isTotal || isFirst { return line.kcal.formatted() }
        return (line.kcal < 0 ? "−" : "+") + abs(line.kcal).formatted()
    }
}

/// A weigh-in from Apple Health.
struct WeightSample: Equatable, Sendable {
    var date: Date
    var kg: Double
}

/// Weight shown as weekly averages, never single weigh-ins (guardrails). Pure, so it's tested.
enum WeightTrend {
    /// Average of the last 7 days' weigh-ins; if there are none, the most recent week that has some.
    static func currentAverage(_ samples: [WeightSample], now: Date = .now, calendar: Calendar = .current) -> Double? {
        guard let latest = samples.map(\.date).max() else { return nil }
        let end = min(now, latest)
        guard let start = calendar.date(byAdding: .day, value: -7, to: end) else { return nil }
        let week = samples.filter { $0.date > start && $0.date <= end }
        guard !week.isEmpty else { return nil }
        let average = week.map(\.kg).reduce(0, +) / Double(week.count)
        return (average * 10).rounded() / 10
    }
}

struct MacroGrams: Equatable, Sendable {
    var protein: Int
    var carbs: Int
    var fat: Int
}

/// Eaten against the target, for the Today ring. Neutral wording either way (guardrails, rule 4):
/// going over is just a number, never a warning colour or a judgement.
struct DayBalance: Equatable, Sendable {
    var target: Int
    var eaten: Int

    var remaining: Int { target - eaten }
    var isOver: Bool { remaining < 0 }
    /// The big number in the ring.
    var amount: Int { abs(remaining) }
    var label: String { isOver ? "above target" : "kcal left" }
    var spokenLabel: String {
        isOver ? "\(amount) kilocalories above today's target" : "\(amount) kilocalories left"
    }
    /// How full the ring is, 0 to 1.
    var ringFraction: Double {
        guard target > 0 else { return 0 }
        return min(1, max(0, Double(eaten) / Double(target)))
    }
}

/// Words the app never uses about food, eating or weight (guardrails, rule 4). Tested against
/// every fixed piece of wording the health screens show.
enum GuardrailWording {
    static let avoided = ["bad", "good food", "cheat", "junk", "guilt", "naughty", "sinful", "failed", "fail",
                          "streak", "blew", "ruined", "earned", "earn", "burn it off", "too much", "warning", "danger"]

    static func avoidedWords(in text: String) -> [String] {
        let lower = text.lowercased()
        let words = Set(lower.split { !$0.isLetter }.map(String.init))
        return avoided.filter { $0.contains(" ") ? lower.contains($0) : words.contains($0) }
    }
}
