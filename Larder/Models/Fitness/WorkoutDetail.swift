import Foundation

/// What Apple Health recorded for one workout (LARD-113), shown when a workout logged through
/// Fitness or the Watch is opened. Anything Health didn't share is nil and simply isn't shown.
struct WorkoutDetail: Equatable, Sendable {
    struct HeartPoint: Equatable, Sendable {
        /// Minutes from the start.
        var minute: Int
        var bpm: Int
    }

    var start: Date
    var end: Date
    var activeKcal: Int?
    /// What the body burned anyway during the workout (basal energy).
    var restingKcal: Int?
    var distanceKm: Double?
    var averageBPM: Int?
    var maxBPM: Int?
    /// Heart rate, averaged minute by minute.
    var heart: [HeartPoint] = []
    var elevationM: Int?
    var isIndoor: Bool?
    /// e.g. "Apple Watch".
    var device: String?

    var minutes: Int { max(0, Int((end.timeIntervalSince(start) / 60).rounded())) }
    var totalKcal: Int? {
        guard let activeKcal, let restingKcal else { return nil }
        return activeKcal + restingKcal
    }
}

/// A heart-rate zone, as a share of maximum heart rate.
enum HeartZone: Int, CaseIterable, Identifiable, Sendable {
    case one = 1, two, three, four, five

    var id: Self { self }
    var name: String {
        switch self {
        case .one: "Easy"
        case .two: "Steady"
        case .three: "Moderate"
        case .four: "Hard"
        case .five: "Maximum"
        }
    }

    /// The bottom of the zone, as a share of maximum heart rate (the common 50/60/70/80/90% split).
    var lowerShare: Double { 0.4 + Double(rawValue) * 0.1 }

    static func zone(bpm: Int, max: Int) -> HeartZone {
        let share = Double(bpm) / Double(max)
        return allCases.last { share >= $0.lowerShare } ?? .one
    }
}

/// The sums and wording for a workout's breakdown. Pure, so it's tested.
enum WorkoutBreakdown {
    struct Stat: Equatable, Identifiable {
        var title: String
        var value: String
        var detail: String?
        var id: String { title }
    }

    struct ZoneTime: Equatable, Identifiable {
        var zone: HeartZone
        var minutes: Int
        var lowerBPM: Int
        var upperBPM: Int?
        var id: HeartZone { zone }
    }

    /// Estimated maximum heart rate: 208 − 0.7 × age (Tanaka, Monahan & Seals, J Am Coll Cardiol
    /// 2001), closer for adults than 220 − age. Nil without an age.
    static func maxHeartRate(age: Int?) -> Int? {
        guard let age, (12...100).contains(age) else { return nil }
        return Int((208 - 0.7 * Double(age)).rounded())
    }

    /// Heart-rate samples averaged into whole minutes from the start, in order.
    static func perMinute(_ samples: [(Date, Double)], start: Date) -> [WorkoutDetail.HeartPoint] {
        var buckets: [Int: (total: Double, count: Int)] = [:]
        for (date, bpm) in samples where bpm > 0 {
            let minute = max(0, Int(date.timeIntervalSince(start) / 60))
            let bucket = buckets[minute] ?? (0, 0)
            buckets[minute] = (bucket.total + bpm, bucket.count + 1)
        }
        return buckets.keys.sorted().compactMap { minute in
            buckets[minute].map { .init(minute: minute, bpm: Int(($0.total / Double($0.count)).rounded())) }
        }
    }

    /// Minutes in each zone, one per minute of heart rate. Empty without heart rate or a maximum.
    static func zones(_ heart: [WorkoutDetail.HeartPoint], max: Int?) -> [ZoneTime] {
        guard let max, max > 0, !heart.isEmpty else { return [] }
        let counts = Dictionary(grouping: heart) { HeartZone.zone(bpm: $0.bpm, max: max) }.mapValues(\.count)
        return HeartZone.allCases.map { zone in
            let next = HeartZone(rawValue: zone.rawValue + 1)
            return ZoneTime(zone: zone, minutes: counts[zone] ?? 0,
                            lowerBPM: Int((zone.lowerShare * Double(max)).rounded()),
                            upperBPM: next.map { Int(($0.lowerShare * Double(max)).rounded()) - 1 })
        }
    }

    /// "5:32 /km" for runs and walks, "24.1 km/h" for rides. Nil for anything else or too short.
    static func pace(km: Double?, minutes: Int, activity: WorkoutActivity) -> String? {
        guard let km, km >= 0.1, minutes > 0 else { return nil }
        switch activity {
        case .run, .walk:
            let secondsPerKm = Int((Double(minutes * 60) / km).rounded())
            return String(format: "%d:%02d /km", secondsPerKm / 60, secondsPerKm % 60)
        case .cycle:
            return String(format: "%.1f km/h", km / (Double(minutes) / 60))
        default:
            return nil
        }
    }

    /// The tiles, in order. Without a breakdown from Health, what the workout list already knew.
    static func stats(_ workout: WorkoutRecord, detail: WorkoutDetail?) -> [Stat] {
        let minutes = detail?.minutes ?? workout.minutes
        var stats = [Stat(title: "Time", value: "\(minutes) min",
                          detail: detail.map { timeRange($0.start, $0.end) })]
        if let active = detail?.activeKcal ?? workout.kcal {
            stats.append(Stat(title: "Active", value: "\(active.formatted()) kcal",
                              detail: detail?.totalKcal.map { "\($0.formatted()) kcal in all" }))
        }
        if let km = detail?.distanceKm {
            stats.append(Stat(title: "Distance", value: String(format: "%.2f km", km),
                              detail: pace(km: km, minutes: minutes, activity: workout.activity)))
        }
        if let average = detail?.averageBPM {
            stats.append(Stat(title: "Average heart rate", value: "\(average) bpm",
                              detail: detail?.maxBPM.map { "Highest \($0) bpm" }))
        }
        if let climb = detail?.elevationM, climb > 0 {
            stats.append(Stat(title: "Climb", value: "\(climb) m", detail: nil))
        }
        return stats
    }

    /// "07:02–07:34".
    static func timeRange(_ start: Date, _ end: Date) -> String {
        let style = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
            .locale(Locale(identifier: "en_GB"))
        return "\(start.formatted(style))–\(end.formatted(style))"
    }

    /// "Apple Watch · Indoor · Fitness+".
    static func sourceLine(_ workout: WorkoutRecord, detail: WorkoutDetail?) -> String {
        var parts = [detail?.device ?? "Apple Health"]
        if let indoor = detail?.isIndoor { parts.append(indoor ? "Indoor" : "Outdoor") }
        if workout.isFitnessPlus { parts.append("Fitness+") }
        return parts.joined(separator: " · ")
    }

    /// How it counts in Larder.
    static func countsLine(_ workout: WorkoutRecord, isToday: Bool) -> String {
        guard let kcal = workout.kcal else {
            return "It counts towards this week's training."
        }
        return isToday
            ? "Its \(kcal.formatted()) kcal are part of today's active burn on Today, and it counts towards this week's training."
            : "Its \(kcal.formatted()) kcal were part of that day's active burn, and it counts towards that week's training."
    }
}

extension WorkoutDetail {
    /// A believable breakdown for previews and the simulator: a warm-up, a steady middle, a cool-down.
    static func sample(_ workout: WorkoutRecord) -> WorkoutDetail {
        let minutes = max(workout.minutes, 1)
        let heart = (0..<minutes).map { minute -> HeartPoint in
            let progress = Double(minute) / Double(minutes)
            let base = progress < 0.15 ? 100 + progress * 300 : progress > 0.85 ? 150 - (progress - 0.85) * 300 : 145
            return HeartPoint(minute: minute, bpm: Int(base) + (minute * 7) % 11 - 5)
        }
        let km: Double? = switch workout.activity {
        case .run: Double(minutes) / 5.6
        case .walk: Double(minutes) / 11
        case .cycle: Double(minutes) / 2.6
        default: nil
        }
        return WorkoutDetail(start: workout.start, end: workout.start.addingTimeInterval(Double(minutes * 60)),
                             activeKcal: workout.kcal, restingKcal: minutes * 2, distanceKm: km,
                             averageBPM: heart.map(\.bpm).reduce(0, +) / heart.count, maxBPM: heart.map(\.bpm).max(),
                             heart: heart, elevationM: workout.activity == .cycle ? 140 : nil,
                             isIndoor: workout.activity == .strength || workout.activity == .hiit,
                             device: "Apple Watch")
    }
}
