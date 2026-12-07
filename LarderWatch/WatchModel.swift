import Foundation
import Observation
import WatchConnectivity
import WidgetKit
import WorkoutKit

/// The Watch end of LA-5. Shows the glance the iPhone sends, starts today's session in Apple's
/// Workout app, and sends "Mark done" back. Nothing from the shared household store comes here.
@MainActor
@Observable
final class WatchModel: NSObject {
    private(set) var glance: WatchGlance?
    var problem: String?
    @ObservationIgnored private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

    override init() {
        super.init()
        glance = GlanceStore.load()
    }

    /// For previews: a fixed glance and no connection.
    init(preview glance: WatchGlance?) {
        super.init()
        self.glance = glance
    }

    func start() {
        guard let session, session.delegate == nil else { return }
        session.delegate = self
        session.activate()
    }

    /// Today's session in Apple's Workout app, which records it. Larder doesn't run its own
    /// workout session (LA-5 scope).
    func startWorkout() async {
        guard let glance, glance.canStartOnWatch, let kind = glance.session,
              let plan = WatchWorkout.plan(for: PlannedDay(date: glance.day, kind: kind, isChanged: glance.custom != nil,
                                                           custom: glance.custom), week: glance.week)
        else { return }
        do {
            try await plan.openInWorkoutApp()
        } catch {
            problem = "Couldn't open the Workout app. Try again, or start it from your iPhone."
        }
    }

    /// Ticks today's session. Shown as done straight away; the iPhone saves it when it gets it.
    func markDone() {
        guard var glance, let kind = glance.session, glance.status == .toDo,
              let data = WatchMessage.encode(WatchMark(day: glance.day, session: kind)), let session else { return }
        let payload: [String: Any] = [WatchMessage.markKey: data]
        if session.isReachable {
            // Straight to the iPhone app. If that fails, queue it instead.
            session.sendMessage(payload, replyHandler: nil) { _ in
                session.transferUserInfo(payload)
            }
        } else {
            // Queued and delivered when the iPhone app next runs.
            session.transferUserInfo(payload)
        }
        glance.status = .done
        receive(glance)
    }

    fileprivate func receive(_ glance: WatchGlance) {
        self.glance = glance
        GlanceStore.save(glance)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

extension WatchModel: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        // The newest context may have arrived while the app was closed.
        guard let glance = WatchMessage.decode(WatchGlance.self, from: session.receivedApplicationContext[WatchMessage.glanceKey])
        else { return }
        Task { @MainActor in self.receiveIfNewer(glance) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        guard let glance = WatchMessage.decode(WatchGlance.self, from: context[WatchMessage.glanceKey]) else { return }
        Task { @MainActor in self.receiveIfNewer(glance) }
    }

    private func receiveIfNewer(_ incoming: WatchGlance) {
        if let glance, glance.sentAt > incoming.sentAt { return }
        receive(incoming)
    }
}
