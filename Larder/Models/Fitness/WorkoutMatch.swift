import Foundation

/// Duplicate workouts (LARD-111): a run from the Watch that's close to, but not quite, the run in
/// the plan (25 minutes against a planned 30) used to show as a second workout beside the planned
/// one, still open. Now the person is asked: replace the planned one with it, keep both, or not now.
/// Pure, so it's tested.
enum WorkoutMatch {
    /// How far a workout's length can be from the planned length and still be "the same" session.
    static let durationTolerance = 0.3

    /// The Health activities that can stand in for a planned session.
    static func activities(for kind: SessionKind) -> Set<WorkoutActivity> {
        switch kind {
        case .strengthA, .strengthB: [.strength]
        case .hiit: [.hiit]
        case .walk: [.walk, .run]
        case .longCardio: [.walk, .run, .cycle]
        case .rest: []
        }
    }

    /// The one place "similar" is defined: the same kind of activity, on the same day, and a length
    /// within about 30% of the planned one.
    static func isSimilar(_ workout: WorkoutRecord, to planned: PlannedDay, calendar: Calendar = TrainingPlanner.calendar) -> Bool {
        guard calendar.isDate(workout.start, inSameDayAs: planned.date),
              activities(for: planned.kind).contains(workout.activity) else { return false }
        let minutes = Double(planned.custom?.minutes ?? planned.kind.minutes)
        guard minutes > 0 else { return false }
        return abs(Double(workout.minutes) - minutes) <= minutes * durationTolerance
    }

    /// Identifies a Health workout across launches: its start to the second, and its activity.
    static func key(_ workout: WorkoutRecord) -> String {
        "\(Int(workout.start.timeIntervalSinceReferenceDate))-\(workout.activity.rawValue)"
    }
}

/// Which planned session a duplicate would replace.
enum PlannedTarget: Hashable, Sendable, Codable {
    case main(Date)
    case extra(UUID)
}

/// A workout that looks like a planned session that isn't done yet.
struct DuplicateSuggestion: Equatable, Sendable {
    var workout: WorkoutRecord
    var target: PlannedTarget
    var planned: PlannedDay
}

/// What the person chose for each duplicate, kept on this phone with the Health data it's about.
struct WorkoutDecisions: Equatable, Sendable, Codable {
    /// Workout key → the planned session it replaced.
    var replaced: [String: PlannedTarget] = [:]
    /// Workouts kept as well as the planned session.
    var kept: Set<String> = []

    static let defaultsKey = "training.workoutDecisions"

    static func load(_ defaults: UserDefaults = .standard) -> WorkoutDecisions {
        guard let data = defaults.data(forKey: defaultsKey),
              let decisions = try? JSONDecoder().decode(WorkoutDecisions.self, from: data) else { return .init() }
        return decisions
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }

    func isDecided(_ workout: WorkoutRecord) -> Bool {
        let key = WorkoutMatch.key(workout)
        return replaced[key] != nil || kept.contains(key)
    }

    /// The workout that replaced a planned session, if one did.
    func workout(for target: PlannedTarget, in workouts: [WorkoutRecord]) -> WorkoutRecord? {
        workouts.first { replaced[WorkoutMatch.key($0)] == target }
    }
}
