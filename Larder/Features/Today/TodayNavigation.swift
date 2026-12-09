import SwiftUI

/// Which day Today shows: 0 is today, 1 yesterday (Tommy, 09/12). Shared so the Week tab's last
/// 7 days can open a day on Today. Lives at the app's root, so it's kept across fold and unfold.
@MainActor @Observable
final class TodayNavigation {
    var daysBack = 0
    /// Whether the last move went to an earlier day, so the new day slides in from the left.
    private(set) var wentBack = true

    /// Moves to a day with a slide (a fade with Reduce Motion). The direction is set first, in its
    /// own update, so the day sliding out goes the right way too.
    func show(daysBack new: Int) {
        guard new != daysBack else { return }
        wentBack = new > daysBack
        Task { @MainActor in
            withAnimation(UIAccessibility.isReduceMotionEnabled ? .easeInOut(duration: 0.2) : .snappy(duration: 0.32)) {
                daysBack = new
            }
        }
    }

    /// How a day comes in and goes out.
    func transition(reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(insertion: .move(edge: wentBack ? .leading : .trailing),
                           removal: .move(edge: wentBack ? .trailing : .leading))
    }
}
