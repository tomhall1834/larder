import AppIntents
import Foundation

/// What the iPhone widgets show (Tommy, 10/12): today's planned meals, which are logged, and
/// calories left. The app writes it to the App Group after anything changes; the widgets only read
/// it. Compiled into the app and the LiveActivities extension.
///
/// The App Group needs the paid developer account, so it's only signed in when LARDER_CLOUDKIT is
/// YES. Without it there's no snapshot and the widgets show buttons that open the app instead.
struct TodaySnapshot: Codable, Equatable, Sendable {
    struct Meal: Codable, Equatable, Sendable, Identifiable {
        /// "breakfast", "lunch" or "dinner".
        var slot: String
        /// The planned recipe, or nil when nothing's planned.
        var title: String?
        var kcal: Int?
        /// When it's usually eaten, from Your day times.
        var time: Date?
        /// The plan entry, for Ate as planned.
        var entryID: String?
        var logged: Bool
        /// What was logged for this meal, e.g. "Toast, Flat white" (Tommy, 16/12). Nil when nothing is.
        var ate: String?
        var ateKcal: Int?

        var id: String { slot }
        /// What the widget shows: what was eaten once logged, otherwise the plan.
        var shownTitle: String? { logged ? ate ?? title : title }
        var shownKcal: Int? { logged && ateKcal != nil ? ateKcal : kcal }
        var name: String { slot.prefix(1).uppercased() + slot.dropFirst() }
    }

    /// Start of the day it's for.
    var day: Date
    var meals: [Meal]
    /// Nil until a goal is set.
    var targetKcal: Int?
    var eatenKcal: Int
    /// Today's snacks, as for a meal's `ate` (Tommy, 16/12).
    var snacks: String?
    var snackKcal: Int?

    static let appGroup = "group.com.tommyhall.Larder"
    static let defaultsKey = "widgets.today"
    static let widgetKinds = ["TodayPlanWidget", "NextMealWidget", "CaloriesLeftWidget"]

    /// The App Group's defaults, or nil when the build isn't signed with it.
    static var shared: UserDefaults? {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) != nil else { return nil }
        return UserDefaults(suiteName: appGroup)
    }

    static func load(from defaults: UserDefaults? = shared) -> TodaySnapshot? {
        guard let data = defaults?.data(forKey: defaultsKey) else { return nil }
        return try? JSONDecoder().decode(TodaySnapshot.self, from: data)
    }

    /// Saves it, and says whether it changed (so widgets are only reloaded when they need to be).
    @discardableResult
    func save(to defaults: UserDefaults? = shared) -> Bool {
        guard let defaults, self != Self.load(from: defaults), let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data, forKey: Self.defaultsKey)
        return true
    }

    func isFor(_ date: Date, calendar: Calendar = .current) -> Bool { calendar.isDate(day, inSameDayAs: date) }

    /// The next planned meal not yet logged, until an hour after its time.
    func next(at now: Date) -> Meal? {
        meals.first { meal in
            guard meal.title != nil, !meal.logged else { return false }
            guard let time = meal.time else { return true }
            return time.addingTimeInterval(3600) > now
        }
    }

    /// Names in the order they were logged: "Toast", "Toast, Flat white", "Toast + 2 more".
    static func summary(_ names: [String]) -> String? {
        let names = names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        switch names.count {
        case 0: return nil
        case 1, 2: return names.joined(separator: ", ")
        default: return "\(names[0]) + \(names.count - 1) more"
        }
    }

    var remainingKcal: Int? { targetKcal.map { $0 - eatenKcal } }

    /// "1,400 kcal left" or "120 above target": neutral wording, as on the Watch (guardrails, rule 4).
    var calorieText: String? {
        guard let remaining = remainingKcal else { return nil }
        return remaining >= 0 ? "\(remaining.formatted()) kcal left" : "\((-remaining).formatted()) above target"
    }

    /// 0 to 1, for the ring.
    var ringFraction: Double {
        guard let targetKcal, targetKcal > 0 else { return 0 }
        return min(1, max(0, Double(eatenKcal) / Double(targetKcal)))
    }

    /// When the widgets should look again: an hour after each meal's time (when "next" moves on),
    /// and midnight.
    func refreshDates(after now: Date, calendar: Calendar = .current) -> [Date] {
        let meals = meals.compactMap { $0.time?.addingTimeInterval(3601) }.filter { $0 > now }
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        return (meals + [midnight].compactMap { $0 }).sorted()
    }
}

extension StockfitLink {
    /// Log food set to one meal: stockfit://log/snack.
    static func log(_ meal: String) -> URL { URL(string: "stockfit://log/\(meal)")! }
    static let logFood = URL(string: "stockfit://log")!
}

/// Ate as planned, from a widget: logs the planned recipe without opening the app. Runs in the
/// app's process, as the Live Activity buttons do.
struct LogPlannedMealIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Ate as planned"
    static let isDiscoverable = false

    @Parameter(title: "Plan entry") var entry: String

    init() {}
    init(entry: String) { self.entry = entry }

    func perform() async throws -> some IntentResult {
        await LiveActivityBridge.atePlanned(entry)
        return .result()
    }
}
