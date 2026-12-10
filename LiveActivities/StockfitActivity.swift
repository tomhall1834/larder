import ActivityKit
import AppIntents
import Foundation

/// Stockfit's Live Activities (LARD-146 to LARD-150): cook timers, a workout, a planned meal, the
/// day's water and a shopping trip. One attributes type, so the extension has one configuration
/// that lays each kind out. Compiled into the app and the LiveActivities extension.
struct StockfitActivity: ActivityAttributes {
    enum Kind: String, Codable, Hashable, Sendable, CaseIterable {
        case timer, workout, meal, water, shopping
    }

    struct ContentState: Codable, Hashable, Sendable {
        /// "Pasta", "Core intervals", "Dinner: Chicken pie", "Water", "Shopping".
        var title: String
        /// The line under it: "Step 3", "40 min · full body", "720 kcal".
        var detail: String
        /// A countdown's end (timer), or when a meal's activity stops being relevant.
        var endsAt: Date?
        /// A paused timer's time left.
        var pausedLeft: TimeInterval?
        /// A workout's start, for the time since.
        var startedAt: Date?
        /// 0 to 1: water against the target, or the share of the list ticked.
        var progress: Double?
        /// "1,250 of 2,000 ml", "8 of 12 left".
        var value: String?
        /// The next shopping item, and its id for Got it.
        var next: String?
        var nextID: String?
        /// The items left on a shopping trip, next first, so more of the list shows (Tommy, 09/12).
        var items: [ShoppingLine]?
        /// A timer that has run out.
        var finished = false
    }

    /// One item left on a shopping trip.
    struct ShoppingLine: Codable, Hashable, Sendable, Identifiable {
        var id: String
        var name: String
    }

    var kind: Kind
    /// What it's about: a timer's id, a plan entry's id, a training day, "water" or "shopping".
    var key: String
    /// A workout's session kind, for Done.
    var info = ""
}

/// Links the activities open in the app. The app reads them in `onOpenURL`.
enum StockfitLink {
    static let scheme = "stockfit"
    static let today = URL(string: "stockfit://today")!
    static let shopping = URL(string: "stockfit://shopping")!
    static let fitness = URL(string: "stockfit://fitness")!
    static let startSession = URL(string: "stockfit://fitness/start")!
    static let recipeTimers = URL(string: "stockfit://today/timers")!

    static func logMeal(_ entry: String) -> URL { URL(string: "stockfit://today/log/\(entry)")! }
}

// MARK: Buttons that work without opening the app

/// The app sets these at launch. A Live Activity's button runs its intent in the app's process,
/// launching it in the background if need be, so they're always set by the time one runs.
@MainActor
enum LiveActivityBridge {
    static var addWater: (@MainActor (Int) async -> Void)?
    static var gotIt: (@MainActor (String) async -> Void)?
    static var workoutDone: (@MainActor (_ day: String, _ kind: String) async -> Void)?
    /// Ate as planned, from a widget (Tommy, 10/12).
    static var logPlanned: (@MainActor (String) async -> Void)?

    static func water(_ ml: Int) async { await addWater?(ml) }
    static func got(_ id: String) async { await gotIt?(id) }
    static func done(day: String, kind: String) async { await workoutDone?(day, kind) }
    static func atePlanned(_ entry: String) async { await logPlanned?(entry) }
}

/// +250, +500 or +750 ml from the water activity (LARD-149).
struct AddWaterIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add water"
    static let isDiscoverable = false

    @Parameter(title: "Millilitres") var ml: Int

    init() {}
    init(ml: Int) { self.ml = ml }

    func perform() async throws -> some IntentResult {
        await LiveActivityBridge.water(ml)
        return .result()
    }
}

/// Got it: ticks the next item off the shopping list (LARD-150).
struct GotShoppingItemIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Got it"
    static let isDiscoverable = false

    @Parameter(title: "Item") var item: String

    init() {}
    init(item: String) { self.item = item }

    func perform() async throws -> some IntentResult {
        await LiveActivityBridge.got(item)
        return .result()
    }
}

/// Done: marks the day's session done (LARD-147).
struct WorkoutDoneIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Workout done"
    static let isDiscoverable = false

    @Parameter(title: "Day") var day: String
    @Parameter(title: "Kind") var kind: String

    init() {}
    init(day: String, kind: String) {
        self.day = day
        self.kind = kind
    }

    func perform() async throws -> some IntentResult {
        await LiveActivityBridge.done(day: day, kind: kind)
        return .result()
    }
}
