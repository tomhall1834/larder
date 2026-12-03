import Foundation
import Observation
import UIKit

/// Keeps the screen on while a recipe is open (LARD-77), so the phone doesn't lock mid-cook.
///
/// On when the recipe appears; off when it's closed, the app goes to the background, the person
/// taps the sun, or after 2 hours. Coming back to the app with the recipe still open turns it on
/// again, unless the person turned it off or the 2 hours ran out.
/// The switch is injected, so this is tested without touching the real screen.
@MainActor @Observable
final class ScreenAwake {
    static let defaultLimit: Duration = .seconds(2 * 60 * 60)

    private(set) var isOn = false

    @ObservationIgnored private let limit: Duration
    @ObservationIgnored private let apply: @MainActor (Bool) -> Void
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var visible = false
    @ObservationIgnored private var active = true
    @ObservationIgnored private var offByPerson = false
    @ObservationIgnored private var expired = false

    /// `apply` defaults to a hold on the app's idle timer, shared by every open recipe.
    init(limit: Duration = ScreenAwake.defaultLimit, apply: (@MainActor (Bool) -> Void)? = nil) {
        self.limit = limit
        if let apply {
            self.apply = apply
        } else {
            let id = UUID()
            self.apply = { on in IdleTimerHold.shared.set(on, for: id) }
        }
    }

    func recipeAppeared() {
        visible = true
        offByPerson = false
        expired = false
        update()
    }

    func recipeDisappeared() {
        visible = false
        update()
    }

    func appActive(_ isActive: Bool) {
        active = isActive
        update()
    }

    /// The sun button: off if it's on, back on (for another 2 hours) if it's off.
    func toggle() {
        if isOn {
            offByPerson = true
        } else {
            offByPerson = false
            expired = false
        }
        update()
    }

    private func update() {
        let wanted = visible && active && !offByPerson && !expired
        guard wanted != isOn else { return }
        isOn = wanted
        apply(wanted)
        timer?.cancel()
        timer = nil
        if wanted {
            let limit = limit
            timer = Task { [weak self] in
                try? await Task.sleep(for: limit)
                guard !Task.isCancelled else { return }
                self?.expire()
            }
        }
    }

    private func expire() {
        expired = true
        update()
    }
}

/// One hold per open recipe on `isIdleTimerDisabled`. The screen stays on while any recipe wants it,
/// so pushing one recipe on top of another can't switch it off in between.
@MainActor
final class IdleTimerHold {
    static let shared = IdleTimerHold { UIApplication.shared.isIdleTimerDisabled = $0 }

    private var holders = Set<UUID>()
    private let apply: @MainActor (Bool) -> Void

    init(apply: @escaping @MainActor (Bool) -> Void) {
        self.apply = apply
    }

    var isHeld: Bool { !holders.isEmpty }

    func set(_ on: Bool, for id: UUID) {
        let before = isHeld
        if on { holders.insert(id) } else { holders.remove(id) }
        if isHeld != before { apply(isHeld) }
    }
}
