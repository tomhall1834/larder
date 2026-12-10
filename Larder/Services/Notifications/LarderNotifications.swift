import Foundation
import OSLog
import SwiftData
import UserNotifications

/// Schedules Larder's notifications and handles their buttons (LARD-139). Every button but "Not today"
/// opens the app where it belongs, so you see what it did (Tommy, 09/12): water and a quick Log it are
/// saved first, then Today opens.
@MainActor
@Observable
final class LarderNotifications: NSObject {
    static let shared = LarderNotifications()
    private static let log = Logger(subsystem: "com.tommyhall.Larder", category: "Notifications")

    /// Where a tapped notification or a button that opens the app wants to go. The root view takes it.
    struct Destination: Equatable {
        let tab: String
        let action: QuickAction?
        let id = UUID()
    }

    private(set) var destination: Destination?
    /// The planned meal a "Log it" that opens the app is for.
    private(set) var logEntry: UUID?
    /// The meal a widget's Log button is for (Tommy, 10/12).
    private(set) var widgetMeal: Meal?
    private var household: HouseholdStore?
    private var container: ModelContainer?
    private var health: HealthModel?

    /// Called once at launch, before any response can arrive.
    func configure(household: HouseholdStore, container: ModelContainer, health: HealthModel) {
        self.household = household
        self.container = container
        self.health = health
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(Self.categories)
    }

    func takeLogEntry() -> UUID? {
        defer { logEntry = nil }
        return logEntry
    }

    func takeLogMeal() -> Meal? {
        defer { widgetMeal = nil }
        return widgetMeal
    }

    func takeDestination() -> Destination? {
        defer { destination = nil }
        return destination
    }

    // MARK: Scheduling

    /// Replaces Larder's pending notifications with the next two days' plan. Water is only planned
    /// when going to the background, as its in-app nudge was (LARD-109).
    func reschedule(includeWater: Bool = false, now: Date = .now) async {
        guard let household, let container else { return }
        let context = container.mainContext
        let defaults = UserDefaults.standard
        var inputs = NotificationInputs(now: now, plan: household.plan, pantry: household.pantry,
                                        enabled: NotificationKind.enabled(in: defaults))
        let range = FoodLogDay.range(for: now)
        let start = range.lowerBound, end = range.upperBound
        let logged = (try? context.fetch(FetchDescriptor<FoodLogEntry>(
            predicate: #Predicate { $0.loggedAt >= start && $0.loggedAt < end }))) ?? []
        inputs.loggedToday = Set(logged.compactMap { MealSlot(rawValue: $0.meal) })
        inputs.sessions = sessions(context: context, now: now)
        inputs.shoppingCount = household.shopping.filter { !$0.isDismissed && $0.boughtAt == nil }.count
        inputs.times = DayTimes.load(defaults)

        // Live Activities (LARD-147 to LARD-149) don't depend on notification permission; each has
        // its own switch (Tommy, 09/12).
        let activities = LiveActivityCenter.shared
        activities.scheduleDay(plan: household.plan, loggedToday: inputs.loggedToday, sessions: inputs.sessions,
                               times: inputs.times, now: now)
        activities.refreshWater(context: context, now: now)
        TodayWidgetFeed.refresh(context: context, plan: household.plan, now: now)

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        if includeWater, !activities.showsWater(now: now) {
            let water = (try? context.fetch(FetchDescriptor<WaterEntry>(
                predicate: #Predicate { $0.loggedAt >= start && $0.loggedAt < end }))) ?? []
            let target = defaults.object(forKey: "water.targetMl") as? Int ?? WaterPlan.defaultTargetMl
            inputs.water = (water.reduce(0) { $0 + $1.ml }, target, NudgeLog.decode(defaults.data(forKey: NudgeLog.defaultsKey) ?? Data()))
        }

        let planned = NotificationPlanner.plan(inputs)
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: pending.filter {
            $0.hasPrefix(NotificationPlanner.prefix) && ($0 != WaterReminder.id || includeWater)
        })
        for note in planned {
            if note.kind == .water {
                // A sent reminder counts towards the day's water nudges, like a dismissed card.
                let log = NudgeLog.decode(defaults.data(forKey: NudgeLog.defaultsKey) ?? Data())
                defaults.set(log.adding(note.date).data, forKey: NudgeLog.defaultsKey)
            }
            let content = UNMutableNotificationContent()
            content.title = note.title
            content.body = note.body
            content.categoryIdentifier = note.category.rawValue
            content.userInfo = note.info.merging(["kind": note.kind.rawValue]) { a, _ in a }
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: note.date)
            let request = UNNotificationRequest(identifier: note.id, content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
            do { try await center.add(request) } catch {
                Self.log.error("Couldn't schedule \(note.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// For trying the buttons (Settings, Notifications, DEBUG): one of each kind, ten seconds apart,
    /// using today's plan and the larder where it can. Ignores quiet hours and the daily limit, and
    /// uses its own identifiers, so rescheduling when the phone locks doesn't remove them.
    func sendTests(now: Date = .now) async -> Int {
        guard let household else { return 0 }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var notes: [(NotificationKind, NotificationCategory, String, String, [String: String])] = [
            (.water, .water, "Water", "You're 750 ml behind. A glass now?", [:]),
        ]
        let meal = household.plan.filter { $0.recipe != nil && $0.cookedAt == nil && $0.day >= today }
            .min { ($0.day, MealSlot.allCases.firstIndex(of: $0.slot) ?? 0) < ($1.day, MealSlot.allCases.firstIndex(of: $1.slot) ?? 0) }
        if let meal, let recipe = meal.recipe {
            notes.append((.meal, recipe.isOutline ? .meal : .dinner, "\(meal.slot.singular.capitalized): \(recipe.title)",
                          "Planned and not logged yet.", ["entry": meal.id.uuidString, "slot": meal.slot.rawValue]))
        } else {
            notes.append((.meal, .mealNoLog, "Dinner: nothing planned", "Plan a meal to try Log it.", [:]))
        }
        let useUp = PantrySorting.sorted(household.pantry.filter { !$0.isStaple }).first?.name ?? "Chicken thighs"
        notes.append((.useBy, .useBy, "Use by tomorrow", "\(useUp). Plan it into a meal?", [:]))
        notes.append((.planWeek, .planWeek, "Plan next week", "Plan my week drafts the meals for you to check.", [:]))
        notes.append((.training, .training, "Today: a 30 minute walk", "Test notification.", [:]))
        notes.append((.shopping, .shopping, "6 things on your shopping list", "Open the list, or send it to Reminders.", [:]))

        let center = UNUserNotificationCenter.current()
        for (index, note) in notes.enumerated() {
            let content = UNMutableNotificationContent()
            content.title = note.2
            content.body = note.3
            content.categoryIdentifier = note.1.rawValue
            content.userInfo = note.4.merging(["kind": note.0.rawValue]) { a, _ in a }
            content.sound = .default
            let request = UNNotificationRequest(identifier: "stockfit-test.\(index)", content: content,
                                                trigger: UNTimeIntervalNotificationTrigger(timeInterval: Double(10 + index * 10), repeats: false))
            try? await center.add(request)
        }
        return notes.count
    }

    /// Asks once, from Settings or a toggle. True if notifications can be shown.
    @discardableResult
    func requestPermission() async -> Bool {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        if granted { await reschedule() }
        return granted
    }

    /// Today's and tomorrow's training sessions that aren't done yet.
    private func sessions(context: ModelContext, now: Date) -> [PlannedDay] {
        let plans = (try? context.fetch(FetchDescriptor<FitnessPlanRecord>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
        let changes = (try? context.fetch(FetchDescriptor<SessionChange>())) ?? []
        let marks = (try? context.fetch(FetchDescriptor<SessionMark>())) ?? []
        let calendar = TrainingPlanner.calendar
        let today = calendar.startOfDay(for: now)
        let dates = [today, calendar.date(byAdding: .day, value: 1, to: today) ?? today]
        let schedule = TrainingSchedule(dates: dates, setup: TrainingSetup(plans: plans, changes: changes),
                                        planStart: plans.first?.startDate ?? now,
                                        workouts: health?.snapshot.workouts ?? [], marked: Set(marks.map(\.day)))
        return dates.compactMap { schedule.day(on: $0) }.filter { !schedule.isDone($0) }
    }

    // MARK: Buttons

    static let categories: Set<UNNotificationCategory> = {
        func action(_ id: NotificationAction, _ title: String, opens: Bool = true) -> UNNotificationAction {
            UNNotificationAction(identifier: id.rawValue, title: title, options: opens ? [.foreground] : [])
        }
        let sets: [NotificationCategory: [UNNotificationAction]] = [
            .water: [action(.water250, "+250 ml"), action(.water500, "+500 ml")],
            .meal: [action(.logIt, "Log it"), action(.notToday, "Not today", opens: false)],
            // "Log it" opens the recipe's sheet so the larder is updated too (Tommy, 08/12).
            .dinner: [action(.cookedIt, "Log it"), action(.notToday, "Not today", opens: false)],
            .mealNoLog: [action(.notToday, "Not today", opens: false)],
            .useBy: [action(.planIt, "Plan it", opens: true)],
            .planWeek: [action(.planWeek, "Plan my week", opens: true)],
            .training: [action(.startSession, "Start", opens: true)],
            .shopping: [action(.openList, "Open list"), action(.sendList, "Send to Reminders")],
        ]
        return Set(sets.map { UNNotificationCategory(identifier: $0.key.rawValue, actions: $0.value, intentIdentifiers: []) })
    }()

    /// Runs a button, or the tap on the notification itself.
    func handle(action: String, info: [String: String], now: Date = .now) async {
        let kind = info["kind"].flatMap(NotificationKind.init(rawValue:))
        switch NotificationAction(rawValue: action) {
        case .water250:
            await addWater(250, now: now)
            destination = Destination(tab: "today", action: nil)
        case .water500:
            await addWater(500, now: now)
            destination = Destination(tab: "today", action: nil)
        case .logIt:
            await logMeal(info: info, now: now)
            destination = Destination(tab: "today", action: nil)
        case .notToday: break
        case .cookedIt:
            logEntry = info["entry"].flatMap(UUID.init(uuidString:))
            destination = Destination(tab: "today", action: .cookedIt)
        case .planIt, .planWeek: destination = Destination(tab: "week", action: .planWeek)
        case .startSession: destination = Destination(tab: "fitness", action: .startSession)
        case .openList: destination = Destination(tab: "shop", action: nil)
        case .sendList: destination = Destination(tab: "shop", action: .sendToReminders)
        case nil:
            // The notification itself was tapped.
            switch kind {
            case .useBy: destination = Destination(tab: "larder", action: nil)
            case .planWeek: destination = Destination(tab: "week", action: nil)
            case .training: destination = Destination(tab: "fitness", action: nil)
            case .shopping: destination = Destination(tab: "shop", action: nil)
            default: destination = Destination(tab: "today", action: nil)
            }
        }
        if NotificationAction(rawValue: action) != nil, destination == nil { await reschedule(now: now) }
    }

    private func addWater(_ ml: Int, now: Date) async {
        guard let container else { return }
        let entry = WaterEntry(ml: ml, loggedAt: now)
        let context = container.mainContext
        context.insert(entry)
        do { try context.save() } catch { context.rollback(); return }
        if await health?.save(entry) != true { HealthSync.queue(water: entry.healthID) }
        LiveActivityCenter.shared.refreshWater(context: context)
    }

    private func logMeal(info: [String: String], now: Date) async {
        guard let id = info["entry"].flatMap(UUID.init(uuidString:)) else { return }
        await logPlanned(entry: id, now: now)
    }

    /// Logs a planned meal as planned: "Log it" on a notification, or Ate as planned on a widget.
    func logPlanned(entry id: UUID, now: Date = .now) async {
        guard let container, let household,
              let entry = household.plan.first(where: { $0.id == id }), let recipe = entry.recipe,
              let log = BackdatedCooking.logEntry(for: recipe, slot: entry.slot, at: now) else { return }
        log.source = "Planned"
        let context = container.mainContext
        context.insert(log)
        do { try context.save() } catch { context.rollback(); return }
        if await health?.save(log) != true { HealthSync.queue(food: log.healthID) }
        LiveActivityCenter.shared.mealLogged(entry: id)
        TodayWidgetFeed.refresh(context: context, plan: household.plan, now: now)
    }

    /// A link from a Live Activity: stockfit://today, /shopping, /fitness, /fitness/start,
    /// /today/log/<plan entry>, /today/timers; and from the widgets, /log and /log/<meal>.
    func open(_ url: URL) {
        guard url.scheme == StockfitLink.scheme else { return }
        let parts = [url.host() ?? ""] + url.pathComponents.filter { $0 != "/" }
        switch (parts.first, parts.dropFirst().first) {
        case ("shopping", _): destination = Destination(tab: "shop", action: nil)
        case ("log", let meal):
            // From a widget: Log food, set to that meal when there is one.
            widgetMeal = meal.flatMap { Meal(rawValue: String($0)) }
            destination = Destination(tab: "today", action: .logFood)
        case ("fitness", "start"?):
            destination = Destination(tab: "fitness", action: .startSession)
        case ("fitness", _): destination = Destination(tab: "fitness", action: nil)
        case ("today", "log"?):
            logEntry = parts.dropFirst(2).first.flatMap { UUID(uuidString: String($0)) }
            destination = Destination(tab: "today", action: logEntry == nil ? .logFood : .cookedIt)
        default: destination = Destination(tab: "today", action: nil)
        }
    }
}

extension LarderNotifications: UNUserNotificationCenterDelegate {
    /// The completion handler goes back on the main thread. The async form of this method finished
    /// on a background thread, and UIKit aborted the app on every tap (Tommy, 09/12: tapping a
    /// notification didn't open the app; crash logs showed the assertion).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping @Sendable () -> Void) {
        let action = response.actionIdentifier
        let info = response.notification.request.content.userInfo.reduce(into: [String: String]()) { result, pair in
            if let key = pair.key as? String, let value = pair.value as? String { result[key] = value }
        }
        Task { @MainActor in
            await LarderNotifications.shared.handle(action: action, info: info)
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

/// Health writes that failed while the phone was locked (Health's data is protected then). Kept on
/// this phone and written on the next open (LARD-139).
@MainActor
enum HealthSync {
    private static let foodKey = "health.pendingFood"
    private static let waterKey = "health.pendingWater"

    static func queue(food id: String, defaults: UserDefaults = .standard) {
        defaults.set((defaults.stringArray(forKey: foodKey) ?? []) + [id], forKey: foodKey)
    }

    static func queue(water id: String, defaults: UserDefaults = .standard) {
        defaults.set((defaults.stringArray(forKey: waterKey) ?? []) + [id], forKey: waterKey)
    }

    /// Tries each waiting write once. Ones that still fail (Health not allowed) are dropped:
    /// logging never depends on Health.
    static func flush(context: ModelContext, health: HealthModel, defaults: UserDefaults = .standard) async {
        let food = defaults.stringArray(forKey: foodKey) ?? []
        let water = defaults.stringArray(forKey: waterKey) ?? []
        guard !food.isEmpty || !water.isEmpty else { return }
        defaults.removeObject(forKey: foodKey)
        defaults.removeObject(forKey: waterKey)
        if !food.isEmpty {
            let entries = (try? context.fetch(FetchDescriptor<FoodLogEntry>(predicate: #Predicate { food.contains($0.healthID) }))) ?? []
            for entry in entries { _ = await health.save(entry) }
        }
        if !water.isEmpty {
            let entries = (try? context.fetch(FetchDescriptor<WaterEntry>(predicate: #Predicate { water.contains($0.healthID) }))) ?? []
            for entry in entries { _ = await health.save(entry) }
        }
    }
}
