import ActivityKit
import Foundation
import OSLog
import SwiftData

/// Starts, updates and ends Stockfit's Live Activities (LARD-146 to LARD-150). There's no server:
/// everything is started from the app while it's open, and meals and workouts are scheduled ahead
/// with iOS 26's start date. On older iOS, or with Live Activities off, the notifications carry on.
@MainActor
final class LiveActivityCenter {
    static let shared = LiveActivityCenter()
    private static let log = Logger(subsystem: "com.tommyhall.Larder", category: "LiveActivities")

    private var household: HouseholdStore?
    private var container: ModelContainer?
    private var health: HealthModel?

    /// Set before launch finishes, so a button pressed on the Lock Screen while the app was closed works.
    func configure(household: HouseholdStore, container: ModelContainer, health: HealthModel) {
        self.household = household
        self.container = container
        self.health = health
        LiveActivityBridge.addWater = { [weak self] ml in await self?.addWater(ml) }
        LiveActivityBridge.gotIt = { [weak self] id in self?.gotItem(id) }
        LiveActivityBridge.workoutDone = { [weak self] day, kind in self?.workoutDone(day: day, kind: kind) }
        LiveActivityBridge.logPlanned = { id in
            guard let uuid = UUID(uuidString: id) else { return }
            await LarderNotifications.shared.logPlanned(entry: uuid)
        }
    }

    var isAllowed: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// Each kind can be switched off in Settings, Notifications (Tommy, 09/12). All on to start with.
    static func isOn(_ kind: StockfitActivity.Kind, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: defaultsKey(kind)) as? Bool ?? true
    }

    static func defaultsKey(_ kind: StockfitActivity.Kind) -> String { "liveActivities.\(kind.rawValue).on" }

    /// A switch changed: ends that kind if it's off, then the caller reschedules.
    func setOn(_ on: Bool, for kind: StockfitActivity.Kind) {
        UserDefaults.standard.set(on, forKey: Self.defaultsKey(kind))
        if !on { end(kind) }
    }

    /// The meal or training times changed: today's scheduled ones are ended so they start again at
    /// the new time when the caller reschedules.
    func timesChanged() {
        end(.meal)
        end(.workout)
        UserDefaults.standard.removeObject(forKey: Self.scheduledKey)
    }

    private func activities(_ kind: StockfitActivity.Kind) -> [Activity<StockfitActivity>] {
        Activity<StockfitActivity>.activities.filter { $0.attributes.kind == kind }
    }

    // MARK: Cook timers (LARD-146)

    /// One activity for the timer finishing soonest; the others are counted in its detail line.
    func syncTimers(_ timers: [CookTimer], now: Date = .now) {
        let live = timers.filter { !$0.isFinished(at: now) || $0.isPaused }
            .sorted { $0.remaining(at: now) < $1.remaining(at: now) }
        guard let first = live.first, isAllowed, Self.isOn(.timer) else {
            end(.timer)
            return
        }
        let others = live.count - 1
        let state = StockfitActivity.ContentState(
            title: first.title,
            detail: first.recipe + (others > 0 ? " · \(others) more timer\(others == 1 ? "" : "s")" : ""),
            endsAt: first.endsAt, pausedLeft: first.pausedRemaining)
        upsert(.timer, key: first.id.uuidString, state: state, staleDate: first.endsAt)
    }

    // MARK: Water (LARD-149)

    static let waterHours = 7..<21

    static func waterDone(total: Int, target: Int) -> Bool { target > 0 && total >= target }

    /// Whether the water activity is showing now: its switch is on, between 07:00 and 21:00.
    func showsWater(now: Date = .now, calendar: Calendar = .current) -> Bool {
        isAllowed && Self.isOn(.water) && Self.waterHours.contains(calendar.component(.hour, from: now))
    }

    /// Shows today's water from 07:00 to 21:00 while its switch is on (Tommy, 09/12).
    /// It goes once the day's target is reached (Tommy, 09/12).
    func syncWater(total: Int, target: Int, now: Date = .now, calendar: Calendar = .current) {
        guard showsWater(now: now, calendar: calendar), !Self.waterDone(total: total, target: target) else {
            end(.water)
            return
        }
        let state = StockfitActivity.ContentState(
            title: "Water", detail: WaterPlan.nudgeText(total: total, target: target),
            progress: target > 0 ? min(1, Double(total) / Double(target)) : nil,
            value: "\(total.formatted()) of \(target.formatted()) ml")
        let closes = calendar.date(bySettingHour: Self.waterHours.upperBound, minute: 0, second: 0, of: now)
        upsert(.water, key: "water", state: state, staleDate: closes)
    }

    // MARK: Shopping trip (LARD-150)

    var isShopping: Bool { !activities(.shopping).isEmpty }

    /// As many as fit on the Lock Screen, in two columns.
    static let shoppingLines = 6

    func startShopping() { syncShopping(start: true) }

    func stopShopping() { end(.shopping) }

    /// Keeps a running trip in step with the list; ends it when everything's ticked.
    func syncShopping(start: Bool = false) {
        guard let household, start || isShopping, isAllowed else { return }
        let all = household.shopping.filter { !$0.isDismissed }
        let left = all.filter { $0.boughtAt == nil }
        guard let next = left.first else {
            end(.shopping)
            return
        }
        let state = StockfitActivity.ContentState(
            title: "Shopping", detail: "Next: \(next.name)",
            progress: all.isEmpty ? nil : Double(all.count - left.count) / Double(all.count),
            value: "\(left.count) of \(all.count) left", next: next.name, nextID: next.id.uuidString,
            items: left.prefix(Self.shoppingLines).map { .init(id: $0.id.uuidString, name: $0.name) })
        upsert(.shopping, key: "shopping", state: state, staleDate: Date.now.addingTimeInterval(3 * 3600))
    }

    private func gotItem(_ id: String) {
        guard let household, let uuid = UUID(uuidString: id) else { return }
        try? household.setBought(uuid, true)
        syncShopping()
    }

    // MARK: Meals and workouts, scheduled (LARD-147, LARD-148)

    /// Schedules today's planned meals and session that haven't happened yet. Run whenever the app
    /// comes and goes, like the notifications.
    func scheduleDay(plan: [PlanEntry], loggedToday: Set<MealSlot>, sessions: [PlannedDay], times: DayTimes = .load(),
                     now: Date = .now, calendar: Calendar = .current) {
        guard isAllowed else { return }
        let today = calendar.startOfDay(for: now)

        // Meals: one each, from its time for an hour, ended once logged.
        var wanted: Set<String> = []
        for slot in MealSlot.allCases where Self.isOn(.meal) {
            guard let entry = PlanMoves.entry(plan, day: today, slot: slot, calendar: calendar),
                  let recipe = entry.recipe, entry.cookedAt == nil, !loggedToday.contains(slot),
                  let start = DayTimes.date(times.minutes(for: slot), on: today, calendar: calendar),
                  start.addingTimeInterval(3600) > now else { continue }
            let key = entry.id.uuidString
            wanted.insert(key)
            let kcal = recipe.kcalText ?? "Planned"
            let state = StockfitActivity.ContentState(
                title: "\(slot.singular.capitalized): \(recipe.title)", detail: kcal,
                endsAt: start.addingTimeInterval(3600), value: kcal)
            schedule(.meal, key: key, state: state, at: start,
                     alert: ("\(slot.singular.capitalized) time", recipe.title), staleDate: start.addingTimeInterval(3600))
        }
        for activity in activities(.meal) where !wanted.contains(activity.attributes.key) {
            let id = activity.id
            Task { await Self.endActivity(id) }
        }

        // Workout: today's session, at the training time unless it's later already.
        let session = sessions.first { calendar.isDate($0.date, inSameDayAs: now) && !$0.kind.isRest }
        guard let session, Self.isOn(.workout),
              let start = DayTimes.date(times.training, on: today, calendar: calendar) else {
            end(.workout)
            return
        }
        let key = ISO8601DateFormatter().string(from: today)
        let state = StockfitActivity.ContentState(title: session.title, detail: session.subtitle)
        schedule(.workout, key: key, info: session.kind.rawValue, state: state, at: max(start, now),
                 alert: ("Today's training", session.title), staleDate: start.addingTimeInterval(3 * 3600))
    }

    /// A meal was logged: its activity goes.
    func mealLogged(entry: UUID?) {
        for activity in activities(.meal) where entry == nil || activity.attributes.key == entry?.uuidString {
            let id = activity.id
            Task { await Self.endActivity(id) }
        }
    }

    /// The session was started in the app: the activity shows the time since.
    func workoutStarted(now: Date = .now) {
        for activity in activities(.workout) {
            var state = activity.content.state
            state.startedAt = now
            let id = activity.id
            let update = ActivityContent(state: state, staleDate: now.addingTimeInterval(3 * 3600))
            Task { await Self.updateActivity(id, update) }
        }
    }

    private func workoutDone(day: String, kind: String) {
        guard let container, let date = ISO8601DateFormatter().date(from: day),
              let kind = SessionKind(rawValue: kind) else { return }
        let context = container.mainContext
        let start = TrainingPlanner.calendar.startOfDay(for: date)
        let marks = (try? context.fetch(FetchDescriptor<SessionMark>())) ?? []
        if !marks.contains(where: { $0.day == start }) {
            context.insert(SessionMark(day: start, kind: kind))
            try? context.save()
        }
        end(.workout)
    }

    // MARK: Water from the Lock Screen

    private func addWater(_ ml: Int) async {
        guard let container else { return }
        let entry = WaterEntry(ml: ml)
        let context = container.mainContext
        context.insert(entry)
        do { try context.save() } catch { context.rollback(); return }
        if await health?.save(entry) != true { HealthSync.queue(water: entry.healthID) }
        refreshWater(context: context)
    }

    /// Reads today's water and updates the activity.
    func refreshWater(context: ModelContext? = nil, now: Date = .now) {
        guard let context = context ?? container?.mainContext else { return }
        let range = FoodLogDay.range(for: now)
        let start = range.lowerBound, end = range.upperBound
        let water = (try? context.fetch(FetchDescriptor<WaterEntry>(
            predicate: #Predicate { $0.loggedAt >= start && $0.loggedAt < end }))) ?? []
        let target = UserDefaults.standard.object(forKey: "water.targetMl") as? Int ?? WaterPlan.defaultTargetMl
        syncWater(total: water.reduce(0) { $0 + $1.ml }, target: target, now: now)
    }

    // MARK: Plumbing

    private func upsert(_ kind: StockfitActivity.Kind, key: String, info: String = "",
                        state: StockfitActivity.ContentState, staleDate: Date?) {
        let content = ActivityContent(state: state, staleDate: staleDate)
        let current = activities(kind)
        if let same = current.first(where: { $0.attributes.key == key }) {
            let id = same.id
            let update = content
            Task { await Self.updateActivity(id, update) }
        } else {
            do {
                _ = try Activity.request(attributes: StockfitActivity(kind: kind, key: key, info: info), content: content)
            } catch {
                Self.log.error("Couldn't start \(kind.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        for other in current where other.attributes.key != key {
            let id = other.id
            Task { await Self.endActivity(id) }
        }
    }

    /// Starts one at `date`, with an alert, on iOS 26 and later; before that, only once it's time.
    private func schedule(_ kind: StockfitActivity.Kind, key: String, info: String = "",
                          state: StockfitActivity.ContentState, at date: Date,
                          alert: (title: String, body: String), staleDate: Date?) {
        if let existing = activities(kind).first(where: { $0.attributes.key == key }) {
            let id = existing.id
            let update = ActivityContent(state: state, staleDate: staleDate)
            Task { await Self.updateActivity(id, update) }
            return
        }
        // A scheduled one may not be listed until it starts: remember what's been asked for.
        let marker = "\(kind.rawValue):\(key):\(Int(date.timeIntervalSince1970))"
        var asked = Set(UserDefaults.standard.stringArray(forKey: Self.scheduledKey) ?? [])
        if date > .now, asked.contains(marker) { return }
        let attributes = StockfitActivity(kind: kind, key: key, info: info)
        let content = ActivityContent(state: state, staleDate: staleDate)
        do {
            if date > .now {
                guard #available(iOS 26.0, *) else { return }
                _ = try Activity.request(attributes: attributes, content: content, pushType: nil, style: .standard,
                                         alertConfiguration: AlertConfiguration(title: "\(alert.title)", body: "\(alert.body)", sound: .default),
                                         start: date)
                asked = asked.filter { Int($0.split(separator: ":").last ?? "") ?? 0 > Int(Date.now.timeIntervalSince1970) - 86_400 }
                asked.insert(marker)
                UserDefaults.standard.set(Array(asked), forKey: Self.scheduledKey)
            } else {
                _ = try Activity.request(attributes: attributes, content: content)
            }
        } catch {
            Self.log.error("Couldn't schedule \(kind.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    private static let scheduledKey = "liveActivities.scheduled"

    /// Looked up by id inside the task, as an Activity can't be sent across.
    private nonisolated static func endActivity(_ id: String) async {
        for activity in Activity<StockfitActivity>.activities where activity.id == id {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private nonisolated static func updateActivity(_ id: String, _ content: ActivityContent<StockfitActivity.ContentState>) async {
        for activity in Activity<StockfitActivity>.activities where activity.id == id {
            await activity.update(content)
        }
    }

    private func end(_ kind: StockfitActivity.Kind) {
        for activity in activities(kind) {
            let id = activity.id
            Task { await Self.endActivity(id) }
        }
    }
}
