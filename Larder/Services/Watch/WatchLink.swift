import Foundation
import Observation
import SwiftData
import SwiftUI
import WatchConnectivity

/// The iPhone end of the Watch app (LA-5, docs/decisions.md section 9).
/// Sends today's glance as the application context (only the latest one matters) and saves
/// "Mark done" from the Watch as a `SessionMark`. Private data only, to this person's own Watch.
@MainActor
@Observable
final class WatchLink: NSObject {
    private(set) var isReachable = false
    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var lastSent: WatchGlance?
    /// The newest glance, kept so it can go once the session is ready or the Watch app appears.
    @ObservationIgnored private var latest: WatchGlance?
    @ObservationIgnored private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

    func start(container: ModelContainer) {
        self.container = container
        guard let session, session.delegate == nil else { return }
        session.delegate = self
        session.activate()
    }

    /// Sends the glance if it changed. WatchConnectivity keeps only the newest context.
    /// If the session isn't ready yet, it goes as soon as it is.
    func send(_ glance: WatchGlance) {
        latest = glance
        guard glance != lastSent, let session, session.activationState == .activated,
              session.isPaired, session.isWatchAppInstalled,
              let data = WatchMessage.encode(glance) else { return }
        do {
            try session.updateApplicationContext([WatchMessage.glanceKey: data])
            lastSent = glance
        } catch {
            // Tried again on the next change, or when the session or Watch changes.
        }
    }

    /// Sends the newest glance again, e.g. after activation or when the Watch app is installed.
    fileprivate func sendLatest() {
        lastSent = nil
        if let latest { send(latest) }
    }

    fileprivate func save(_ mark: WatchMark) {
        guard let context = container?.mainContext else { return }
        let start = TrainingPlanner.calendar.startOfDay(for: mark.day)
        let existing = (try? context.fetch(FetchDescriptor<SessionMark>(predicate: #Predicate { $0.day == start }))) ?? []
        guard existing.isEmpty else { return }
        context.insert(SessionMark(day: start, kind: mark.session))
        try? context.save()
    }
}

extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        let reachable = session.isReachable
        Task { @MainActor in
            self.isReachable = reachable
            self.sendLatest()
        }
    }

    /// Pairing a Watch or installing the Watch app.
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.sendLatest() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Switching Watches: activate again for the new one.
        session.activate()
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in self.isReachable = reachable }
    }

    /// "Mark done", queued while the iPhone app wasn't running.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let mark = WatchMessage.decode(WatchMark.self, from: userInfo[WatchMessage.markKey]) else { return }
        Task { @MainActor in self.save(mark) }
    }

    /// "Mark done", sent straight across while both apps were reachable.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let mark = WatchMessage.decode(WatchMark.self, from: message[WatchMessage.markKey]) else { return }
        Task { @MainActor in self.save(mark) }
    }
}

/// Keeps the Watch up to date: rebuilds the glance whenever a goal, a log, the plan or a mark
/// changes, when the app comes forward, and at midnight. Attach once, at the root.
struct WatchGlanceSender: ViewModifier {
    @Environment(WatchLink.self) private var link
    @Environment(HealthModel.self) private var health
    @Environment(\.scenePhase) private var scenePhase
    @State private var day = Calendar.current.startOfDay(for: .now)

    func body(content: Content) -> some View {
        content
            .background { GlanceSource(day: day, workouts: health.snapshot.workouts) { link.send($0) }.id(day) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { day = Calendar.current.startOfDay(for: .now) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                day = Calendar.current.startOfDay(for: .now)
            }
    }
}

/// The private queries behind the glance, for one day.
private struct GlanceSource: View {
    let workouts: [WorkoutRecord]
    let onChange: (WatchGlance) -> Void
    @Query(sort: \GoalRecord.createdAt, order: .reverse) private var goals: [GoalRecord]
    @Query(sort: \FitnessPlanRecord.createdAt, order: .reverse) private var plans: [FitnessPlanRecord]
    @Query private var marks: [SessionMark]
    @Query private var changes: [SessionChange]
    @Query private var logged: [FoodLogEntry]

    init(day: Date, workouts: [WorkoutRecord], onChange: @escaping (WatchGlance) -> Void) {
        self.workouts = workouts
        self.onChange = onChange
        let end = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day
        _logged = Query(filter: #Predicate<FoodLogEntry> { $0.loggedAt >= day && $0.loggedAt < end })
    }

    private var glance: WatchGlance {
        WatchGlance.make(targetKcal: goals.first?.dailyTargetKcal, eatenKcal: logged.reduce(0) { $0 + $1.kcal },
                         planStart: plans.first?.startDate, setup: TrainingSetup(plans: plans, changes: changes),
                         marked: Set(marks.map(\.day)), workouts: workouts)
    }

    var body: some View {
        // Compare without the send time, so only real changes go to the Watch.
        let current = glance
        Color.clear
            .onAppear { onChange(current) }
            .onChange(of: Fingerprint(current)) { onChange(current) }
    }

    private struct Fingerprint: Equatable {
        let target: Int?, eaten: Int, session: SessionKind?, status: WatchGlance.SessionStatus, day: Date, week: Int
        let custom: CustomSession?
        init(_ glance: WatchGlance) {
            target = glance.targetKcal; eaten = glance.eatenKcal; session = glance.session
            status = glance.status; day = glance.day; week = glance.week; custom = glance.custom
        }
    }
}
