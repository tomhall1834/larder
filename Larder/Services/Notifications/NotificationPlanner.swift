import Foundation

/// The five kinds of notification (LARD-139, canvas page "Icon and notifications"). Each can be
/// switched off in Settings, Notifications.
enum NotificationKind: String, CaseIterable, Identifiable, Sendable {
    case water, meal, useBy, planWeek, training, shopping

    var id: Self { self }

    var title: String {
        switch self {
        case .water: "Water when you're behind"
        case .meal: "Planned meals not logged"
        case .useBy: "Food to use up"
        case .planWeek: "Plan next week"
        case .training: "Today's training"
        case .shopping: "Your shopping list"
        }
    }

    var detail: String {
        switch self {
        case .water: "Add a glass straight from the notification."
        case .meal: "An hour after the meal's time, if it isn't logged."
        case .useBy: "The morning before something's use-by date."
        case .planWeek: "Sunday at 5 pm."
        case .training: "An hour before your training time."
        case .shopping: "Saturday at 9 am, if there's anything on it."
        }
    }

    /// Water keeps the key its reminder toggle already used (LARD-109), off by default.
    var defaultsKey: String { self == .water ? "water.reminders" : "notify.\(rawValue)" }
    var isOnByDefault: Bool { self != .water }

    /// Which wins when a day has more than the limit: the lower the number, the more it matters.
    var priority: Int {
        switch self {
        case .meal: 0
        case .training: 1
        case .useBy: 2
        case .planWeek: 3
        case .shopping: 3
        case .water: 4
        }
    }

    static func enabled(in defaults: UserDefaults = .standard) -> Set<NotificationKind> {
        Set(allCases.filter { kind in
            defaults.object(forKey: kind.defaultsKey) == nil ? kind.isOnByDefault : defaults.bool(forKey: kind.defaultsKey)
        })
    }
}

/// The buttons on a notification. Raw values are the action identifiers.
enum NotificationAction: String, Sendable {
    case water250 = "water.250"
    case water500 = "water.500"
    case logIt = "meal.log"
    case notToday = "meal.skip"
    case cookedIt = "meal.cooked"
    case planIt = "useBy.plan"
    case planWeek = "planWeek.open"
    case startSession = "training.start"
    case openList = "shopping.open"
    case sendList = "shopping.send"
}

/// The button sets, by category identifier.
enum NotificationCategory: String, CaseIterable, Sendable {
    case water, meal, dinner, mealNoLog, useBy, planWeek, training, shopping
}

/// One notification to schedule.
struct PlannedNotification: Equatable, Sendable {
    let id: String
    let kind: NotificationKind
    let category: NotificationCategory
    let date: Date
    let title: String
    let body: String
    var info: [String: String] = [:]
}

/// What the planner looks at. Built from the stores on the main actor; the planner itself is pure.
struct NotificationInputs: Sendable {
    var now: Date
    var plan: [PlanEntry] = []
    /// Meals already logged today.
    var loggedToday: Set<MealSlot> = []
    var pantry: [PantryItem] = []
    /// Training sessions for today and tomorrow that aren't done yet.
    var sessions: [PlannedDay] = []
    /// Today's water, if the reminder is on.
    var water: (total: Int, target: Int, log: NudgeLog)?
    var enabled: Set<NotificationKind> = Set(NotificationKind.allCases)
    /// Things left to buy, for the weekly reminder (LARD-151).
    var shoppingCount = 0
    /// When this person eats and trains (Tommy, 09/12).
    var times = DayTimes()
}

/// Works out the next two days' notifications, plus Sunday's "plan next week" (LARD-139). Pure, so it's tested.
enum NotificationPlanner {
    /// Nothing between 21:00 and 07:00.
    static let quietStart = 21
    static let quietEnd = 7
    /// At most this many a day.
    static let dailyLimit = 5
    /// Every identifier starts with this, so rescheduling replaces only Larder's own.
    static let prefix = "larder."

    static let morning = (hour: 8, minute: 0)
    static let planWeekTime = (weekday: 1, hour: 17) // Sunday
    static let shoppingTime = (weekday: 7, hour: 9) // Saturday (LARD-151)

    static func plan(_ inputs: NotificationInputs, calendar: Calendar = .current) -> [PlannedNotification] {
        let now = inputs.now
        let today = calendar.startOfDay(for: now)
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else { return [] }
        var result: [PlannedNotification] = []

        if inputs.enabled.contains(.meal) {
            result += meals(inputs, days: [today, tomorrow], calendar: calendar)
        }
        if inputs.enabled.contains(.useBy) {
            result += useBy(inputs.pantry, days: [today, tomorrow], calendar: calendar)
        }
        if inputs.enabled.contains(.training) {
            for session in inputs.sessions where !session.kind.isRest {
                let day = calendar.startOfDay(for: session.date)
                // An hour before training, but not inside quiet hours (Tommy, 09/12).
                let at = max(inputs.times.training - DayTimes.trainingReminderLead, quietEnd * 60)
                guard day == today || day == tomorrow,
                      let date = DayTimes.date(at, on: day, calendar: calendar) else { continue }
                result.append(PlannedNotification(
                    id: prefix + "training." + key(day), kind: .training, category: .training, date: date,
                    title: "Today: \(session.title)", body: session.subtitle))
            }
        }
        if inputs.enabled.contains(.planWeek),
           let sunday = calendar.nextDate(after: now, matching: DateComponents(hour: planWeekTime.hour, minute: 0,
                                                                                weekday: planWeekTime.weekday),
                                          matchingPolicy: .nextTime) {
            result.append(PlannedNotification(
                id: prefix + "planWeek", kind: .planWeek, category: .planWeek, date: sunday,
                title: "Plan next week", body: "Plan my week drafts the meals for you to check."))
        }
        if inputs.enabled.contains(.shopping), inputs.shoppingCount > 0,
           let saturday = calendar.nextDate(after: now, matching: DateComponents(hour: shoppingTime.hour, minute: 0,
                                                                                  weekday: shoppingTime.weekday),
                                            matchingPolicy: .nextTime) {
            let count = inputs.shoppingCount
            result.append(PlannedNotification(
                id: prefix + "shopping", kind: .shopping, category: .shopping, date: saturday,
                title: "\(count) thing\(count == 1 ? "" : "s") on your shopping list",
                body: "Open the list, or send it to Reminders."))
        }
        if inputs.enabled.contains(.water), let water = inputs.water {
            let fire = now.addingTimeInterval(WaterPlan.nudgeGap)
            if WaterReminder.shouldSchedule(total: water.total, target: water.target, at: fire, log: water.log, calendar: calendar) {
                result.append(PlannedNotification(
                    id: prefix + "water", kind: .water, category: .water, date: fire,
                    title: "Water", body: WaterPlan.nudgeText(total: water.total, target: water.target)))
            }
        }
        return limit(result.filter { $0.date > now && !isQuiet($0.date, calendar: calendar) }, calendar: calendar)
    }

    static func isQuiet(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= quietStart || hour < quietEnd
    }

    /// Keeps the most important `dailyLimit` on each day, then puts them in time order.
    static func limit(_ notes: [PlannedNotification], calendar: Calendar = .current) -> [PlannedNotification] {
        let byDay = Dictionary(grouping: notes) { calendar.startOfDay(for: $0.date) }
        return byDay.values.flatMap { day in
            day.sorted { ($0.kind.priority, $0.date) < ($1.kind.priority, $1.date) }.prefix(dailyLimit)
        }
        .sorted { $0.date < $1.date }
    }

    private static func meals(_ inputs: NotificationInputs, days: [Date], calendar: Calendar) -> [PlannedNotification] {
        days.flatMap { day -> [PlannedNotification] in
            MealSlot.allCases.compactMap { slot in
                guard let entry = PlanMoves.entry(inputs.plan, day: day, slot: slot, calendar: calendar),
                      let recipe = entry.recipe, entry.cookedAt == nil,
                      !(calendar.isDate(day, inSameDayAs: inputs.now) && inputs.loggedToday.contains(slot)),
                      let date = DayTimes.date(inputs.times.minutes(for: slot) + DayTimes.logReminderDelay,
                                               on: day, calendar: calendar) else { return nil }
                let canLog = recipe.nutritionPerServing != nil
                // A recipe goes through its sheet, so the larder is updated (Tommy, 08/12); an outline logs in place.
                let category: NotificationCategory = !recipe.isOutline ? .dinner : canLog ? .meal : .mealNoLog
                let when = slot == .dinner ? "tonight" : "for \(slot.singular)"
                return PlannedNotification(
                    id: prefix + "meal." + key(day) + "." + slot.rawValue, kind: .meal, category: category, date: date,
                    title: "\(slot.singular.capitalized): \(recipe.title)",
                    body: "Planned \(when) and not logged yet.",
                    info: ["entry": entry.id.uuidString, "slot": slot.rawValue])
            }
        }
    }

    /// The morning before: one notification a day, naming everything with that use-by date.
    private static func useBy(_ pantry: [PantryItem], days: [Date], calendar: Calendar) -> [PlannedNotification] {
        days.compactMap { day in
            guard let next = calendar.date(byAdding: .day, value: 1, to: day),
                  let date = time(on: day, morning.hour, morning.minute, calendar) else { return nil }
            let items = PantrySorting.sorted(pantry.filter { item in
                !item.isStaple && item.useBy.map { calendar.isDate($0, inSameDayAs: next) } == true
            })
            guard !items.isEmpty else { return nil }
            let names = items.prefix(4).map { $0.name.lowercased() }
            let list = ListFormatter.localizedString(byJoining: names) + (items.count > 4 ? " and more" : "")
            return PlannedNotification(
                id: prefix + "useBy." + key(day), kind: .useBy, category: .useBy, date: date,
                title: "Use by tomorrow", body: list.prefix(1).uppercased() + list.dropFirst() + ". Plan \(items.count == 1 ? "it" : "them") into a meal?")
        }
    }

    private static func time(on day: Date, _ hour: Int, _ minute: Int, _ calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
    }

    private static func key(_ day: Date) -> String {
        String(Int(day.timeIntervalSince1970))
    }
}
