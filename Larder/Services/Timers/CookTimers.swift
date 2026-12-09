import Foundation
import Observation
@preconcurrency import UserNotifications

/// One running recipe-step timer (LARD-82).
struct CookTimer: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var recipe: String
    /// 1-based step number.
    var step: Int
    /// Which duration in the step, for a step with more than one.
    var index = 0
    var seconds: Int
    /// When it finishes, while running.
    var endsAt: Date?
    /// What's left, while paused.
    var pausedRemaining: TimeInterval?

    var isPaused: Bool { pausedRemaining != nil }

    func remaining(at now: Date) -> TimeInterval {
        pausedRemaining ?? max(0, endsAt?.timeIntervalSince(now) ?? 0)
    }

    func isFinished(at now: Date) -> Bool { !isPaused && remaining(at: now) <= 0 }

    var title: String { "Step \(step) · \(recipe)" }

    /// "4:05" or "1:02:00", rounding up so it reads 0:00 only when done.
    static func clock(_ remaining: TimeInterval) -> String {
        let total = Int(remaining.rounded(.up))
        let hours = total / 3600, minutes = total % 3600 / 60, seconds = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
                         : String(format: "%d:%02d", minutes, seconds)
    }
}

/// Where "timer done" notifications go. Injected, so scheduling is tested without the system.
@MainActor
protocol TimerNotifying {
    /// Asks the first time. False if the person said no.
    func allowed() async -> Bool
    func schedule(id: UUID, title: String, after: TimeInterval)
    func cancel(id: UUID)
}

struct LocalTimerNotifier: TimerNotifying {
    func allowed() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func schedule(id: UUID, title: String, after: TimeInterval) {
        let content = UNMutableNotificationContent()
        content.title = "Timer done"
        content.body = title
        content.sound = UNNotificationSound(named: UNNotificationSoundName("chime.wav"))
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, after), repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id.uuidString, content: content, trigger: trigger))
    }

    func cancel(id: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }
}

/// Every running timer, app-wide, kept across leaving the recipe and relaunching. While the app is
/// open it plays the chime itself; otherwise the local notification does.
@MainActor @Observable
final class CookTimers {
    static let shared = CookTimers(notifier: LocalTimerNotifier(), defaults: .standard,
                                   onChange: { LiveActivityCenter.shared.syncTimers($0) })
    static let key = "cook.timers"

    private(set) var timers: [CookTimer] = []
    private(set) var notificationsOff = false
    /// Bumped as timers finish, so views re-read.
    private(set) var finishedCount = 0

    @ObservationIgnored private let notifier: any TimerNotifying
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let onFinish: @MainActor () -> Void
    /// The Live Activity follows the timers (LARD-146).
    @ObservationIgnored private let onChange: @MainActor ([CookTimer]) -> Void
    @ObservationIgnored private var announced = Set<UUID>()
    @ObservationIgnored private var watcher: Task<Void, Never>?

    init(notifier: any TimerNotifying, defaults: UserDefaults,
         now: @escaping @MainActor () -> Date = { .now },
         onFinish: @escaping @MainActor () -> Void = { Feedback.play(.timerDone) },
         onChange: @escaping @MainActor ([CookTimer]) -> Void = { _ in }) {
        self.notifier = notifier
        self.defaults = defaults
        self.now = now
        self.onFinish = onFinish
        self.onChange = onChange
        if let data = defaults.data(forKey: Self.key), let saved = try? JSONDecoder().decode([CookTimer].self, from: data) {
            timers = saved
            // Already over before this launch: the notification said so.
            announced = Set(saved.filter { $0.isFinished(at: now()) }.map(\.id))
        }
        watch()
    }

    func timer(recipe: String, step: Int, index: Int) -> CookTimer? {
        timers.first { $0.recipe == recipe && $0.step == step && $0.index == index }
    }

    /// Starts a timer, or restarts the one already on that step.
    @discardableResult
    func start(recipe: String, step: Int, index: Int = 0, seconds: Int) -> CookTimer {
        if let old = timer(recipe: recipe, step: step, index: index) { cancel(old.id) }
        let timer = CookTimer(recipe: recipe, step: step, index: index, seconds: seconds,
                              endsAt: now().addingTimeInterval(TimeInterval(seconds)))
        timers.append(timer)
        notify(timer)
        changed()
        return timer
    }

    func pause(_ id: UUID) {
        edit(id) { timer in
            guard !timer.isPaused, !timer.isFinished(at: now()) else { return }
            timer.pausedRemaining = timer.remaining(at: now())
            timer.endsAt = nil
        }
    }

    func resume(_ id: UUID) {
        edit(id) { timer in
            guard let left = timer.pausedRemaining else { return }
            timer.endsAt = now().addingTimeInterval(left)
            timer.pausedRemaining = nil
        }
    }

    /// +1 min. On a finished timer it starts another minute.
    func addMinute(_ id: UUID) {
        edit(id) { timer in
            if let left = timer.pausedRemaining {
                timer.pausedRemaining = left + 60
            } else {
                timer.endsAt = now().addingTimeInterval(timer.remaining(at: now()) + 60)
            }
            announced.remove(id)
        }
    }

    func cancel(_ id: UUID) {
        notifier.cancel(id: id)
        timers.removeAll { $0.id == id }
        announced.remove(id)
        changed()
    }

    /// Chimes once for anything that has just finished.
    func checkFinished() {
        let done = timers.filter { $0.isFinished(at: now()) && !announced.contains($0.id) }
        guard !done.isEmpty else { return }
        announced.formUnion(done.map(\.id))
        finishedCount += done.count
        onChange(timers)
        // Long over (the app was in the background): the notification already chimed.
        if done.contains(where: { now().timeIntervalSince($0.endsAt ?? now()) < 3 }) { onFinish() }
    }

    private func edit(_ id: UUID, _ change: (inout CookTimer) -> Void) {
        guard let index = timers.firstIndex(where: { $0.id == id }) else { return }
        change(&timers[index])
        notifier.cancel(id: id)
        notify(timers[index])
        changed()
    }

    private func notify(_ timer: CookTimer) {
        guard !timer.isPaused else { return }
        let left = timer.remaining(at: now())
        guard left > 0 else { return }
        notifier.schedule(id: timer.id, title: timer.title, after: left)
        Task {
            notificationsOff = !(await notifier.allowed())
            // The first request can be answered after the add above was refused: add it again.
            if !notificationsOff, let current = timers.first(where: { $0.id == timer.id }), !current.isPaused {
                notifier.schedule(id: current.id, title: current.title, after: current.remaining(at: now()))
            }
        }
    }

    private func changed() {
        defaults.set(try? JSONEncoder().encode(timers), forKey: Self.key)
        onChange(timers)
        watch()
    }

    private func watch() {
        watcher?.cancel()
        guard timers.contains(where: { !$0.isPaused && !announced.contains($0.id) }) else { watcher = nil; return }
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                self?.checkFinished()
            }
        }
    }
}
