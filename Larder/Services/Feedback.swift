import AVFoundation
import SwiftUI
import UIKit

/// Something worth a little haptic and sound (LARD-81).
enum FeedbackEvent: CaseIterable, Sendable {
    case tap, use, tick, move, cooked, success, error, timerDone

    enum Haptic: Equatable, Sendable { case light, medium, selection, success, warning, error }

    var haptic: Haptic {
        switch self {
        case .tap: .light
        case .use: .medium
        case .tick, .move: .selection
        case .cooked, .success, .timerDone: .success
        case .error: .error
        }
    }

    /// The bundled sound, if any. Moves, errors and plain successes stay silent: a buzz is enough.
    var sound: String? {
        switch self {
        case .tap, .use: "tap"
        case .tick: "tick"
        case .cooked: "cooked"
        case .timerDone: "chime"
        case .move, .success, .error: nil
        }
    }
}

/// Plays haptics and the soft tap sounds. Sounds use the `.ambient` audio session, so the
/// silent switch mutes them and they mix with music; Settings has a Sounds switch (default on).
/// Haptics follow the system's own setting.
@MainActor
final class Feedback {
    static let shared = Feedback()
    static let soundsKey = "feedback.sounds"

    private let defaults: UserDefaults
    private var players: [String: AVAudioPlayer] = [:]
    private var sessionReady = false

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var soundsOn: Bool { defaults.object(forKey: Self.soundsKey) as? Bool ?? true }

    /// What `play` would do, without doing it. Tested.
    func plan(_ event: FeedbackEvent) -> (haptic: FeedbackEvent.Haptic, sound: String?) {
        (event.haptic, soundsOn ? event.sound : nil)
    }

    static func play(_ event: FeedbackEvent) { shared.play(event) }

    func play(_ event: FeedbackEvent) {
        let plan = plan(event)
        haptic(plan.haptic)
        if let sound = plan.sound { playSound(sound) }
    }

    private func haptic(_ haptic: FeedbackEvent.Haptic) {
        switch haptic {
        case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.7)
        case .selection: UISelectionFeedbackGenerator().selectionChanged()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .error: UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func playSound(_ name: String) {
        if !sessionReady {
            // Ambient: respects the silent switch and never stops the person's music.
            try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
            sessionReady = true
        }
        if players[name] == nil, let url = Bundle.main.url(forResource: name, withExtension: "wav") {
            let player = try? AVAudioPlayer(contentsOf: url)
            player?.volume = 0.5
            player?.prepareToPlay()
            players[name] = player
        }
        guard let player = players[name] else { return }
        player.currentTime = 0
        player.play()
    }
}

extension Animation {
    /// The app's standard spring, or none when Reduce Motion is on.
    static func larder(_ reduceMotion: Bool) -> Animation? { reduceMotion ? nil : .snappy(duration: 0.3) }
}

/// Animates a change unless Reduce Motion is on.
@MainActor
func withLarderAnimation<Result>(_ body: () throws -> Result) rethrows -> Result {
    try withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .snappy(duration: 0.3), body)
}

/// A small burst of dots from the middle of a view, for "Cooked it" (LARD-81). Nothing with Reduce Motion.
struct CelebrationBurst: View {
    var trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 1

    private let colors: [Color] = [.accent, .warntext, .hero, .accenttext]

    var body: some View {
        GeometryReader { proxy in
            let centre = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            ZStack {
                ForEach(0..<12, id: \.self) { index in
                    let angle = Double(index) / 12 * 2 * .pi
                    let reach = min(proxy.size.width, 160) / 2 * progress
                    Circle()
                        .fill(colors[index % colors.count])
                        .frame(width: 7, height: 7)
                        .position(x: centre.x + cos(angle) * reach, y: centre.y + sin(angle) * reach * 0.8)
                        .opacity(progress < 1 ? 1 - Double(progress) : 0)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: trigger) {
            guard !reduceMotion else { return }
            progress = 0
            withAnimation(.easeOut(duration: 0.8)) { progress = 1 }
        }
    }
}
