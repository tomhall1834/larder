import SwiftUI

/// Which day Today shows: 0 is today, 1 yesterday (Tommy, 09/12). Shared so the Week tab's last
/// 7 days can open a day on Today. Lives at the app's root, so it's kept across fold and unfold.
@MainActor @Observable
final class TodayNavigation {
    var daysBack = 0
}
