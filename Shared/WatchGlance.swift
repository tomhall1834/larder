import Foundation

/// What the Watch shows: today's calories left and today's session.
/// Built on the iPhone from private data only (never the shared household store) and sent to
/// the person's own paired Watch with WatchConnectivity. The Watch only displays it; targets,
/// the calorie floor and the training plan are all worked out on the iPhone.
struct WatchGlance: Codable, Equatable, Sendable {
    enum SessionStatus: String, Codable, Sendable {
        case toDo, done, rest
    }

    /// Start of the day the numbers are for.
    var day: Date
    /// Nil until the person has set a goal on the iPhone.
    var targetKcal: Int?
    var eatenKcal: Int
    /// Nil when there's no training plan yet.
    var session: SessionKind?
    var status: SessionStatus
    /// Week of the training plan, so the Watch builds the same exercises as the iPhone.
    var week: Int
    var sentAt: Date
    /// Today's session when Claude wrote it (LARD-93), so the Watch starts the same exercises.
    var custom: CustomSession?

    /// Calories left (negative when above target), or nil without a goal.
    var remainingKcal: Int? { targetKcal.map { $0 - eatenKcal } }

    /// "1,400 kcal left" or "120 above target". Neutral wording, no judgement (guardrails, rule 4).
    var calorieText: String? {
        guard let remaining = remainingKcal else { return nil }
        return remaining >= 0 ? "\(remaining.formatted()) kcal left" : "\((-remaining).formatted()) above target"
    }

    /// How full the ring is, 0 to 1.
    var ringFraction: Double {
        guard let targetKcal, targetKcal > 0 else { return 0 }
        return min(1, max(0, Double(eatenKcal) / Double(targetKcal)))
    }

    /// Yesterday's numbers would mislead, so the Watch asks for the iPhone instead.
    func isCurrent(now: Date = .now, calendar: Calendar = .current) -> Bool {
        calendar.isDate(day, inSameDayAs: now)
    }

    /// Whether "Start" can hand this session to the Workout app (Fitness+ days start on the iPhone).
    var canStartOnWatch: Bool {
        guard let session, status != .rest else { return false }
        // Sessions Larder wrote run on the Watch; the standard HIIT one is a Fitness+ workout.
        return custom != nil || session != .hiit
    }

    /// Builds today's glance. Pure, so it's tested.
    static func make(now: Date = .now, targetKcal: Int?, eatenKcal: Int,
                     planStart: Date?, setup: TrainingSetup?, marked: Set<Date>, workouts: [WorkoutRecord],
                     calendar: Calendar = TrainingPlanner.calendar) -> WatchGlance {
        let day = calendar.startOfDay(for: now)
        var session: SessionKind?
        var custom: CustomSession?
        var status = SessionStatus.rest
        var week = 1
        if let planStart, let setup {
            week = TrainingPlanner.weekNumber(planStart: planStart, on: now, calendar: calendar)
            let days = setup.adjustedWeek(containing: now, workouts: workouts, marked: marked, today: now, calendar: calendar)
            if let today = days.first(where: { calendar.isDate($0.date, inSameDayAs: now) }) {
                session = today.kind
                custom = today.custom
                if today.kind.isRest {
                    status = .rest
                } else {
                    status = TrainingPlanner.isDone(today, workouts: workouts, marked: marked, calendar: calendar) ? .done : .toDo
                }
            }
        }
        return WatchGlance(day: day, targetKcal: targetKcal, eatenKcal: max(0, eatenKcal), session: session,
                           status: status, week: week, sentAt: now, custom: custom)
    }
}

/// "Mark done" from the Watch, sent to the iPhone, which saves it as a `SessionMark`.
struct WatchMark: Codable, Equatable, Sendable {
    var day: Date
    var session: SessionKind
}

/// The keys and coding used on both sides of WatchConnectivity.
enum WatchMessage {
    static let glanceKey = "glance"
    static let markKey = "mark"

    static func encode<T: Encodable>(_ value: T) -> Data? { try? JSONEncoder().encode(value) }
    static func decode<T: Decodable>(_ type: T.Type, from data: Any?) -> T? {
        guard let data = data as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

/// The latest glance, kept in the App Group so the complications can read it.
enum GlanceStore {
    static let appGroup = "group.com.tommyhall.Larder"
    private static let key = "watch.glance"

    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    static func load() -> WatchGlance? {
        WatchMessage.decode(WatchGlance.self, from: defaults?.data(forKey: key))
    }

    static func save(_ glance: WatchGlance) {
        guard let data = WatchMessage.encode(glance) else { return }
        defaults?.set(data, forKey: key)
    }
}
