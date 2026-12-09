import SwiftUI

/// The one press state for every tappable control (LARD-144): a little smaller (0.97) and dimmed
/// while held, over 0.12 s, with a light tap on press. Reduce Motion keeps the dim and drops the
/// scale. Style C's filled and outline buttons use the same `PressEffect`, so nothing has its own
/// copy.
///
/// `.buttonStyle(.pressable)` and `.borderless` aren't used in the app: `ButtonStyleLintTests` fails if
/// they come back. Buttons in Lists, Forms, toolbars and alerts keep the system's own highlight.
struct PressableButtonStyle: ButtonStyle {
    enum Haptic: Sendable {
        /// A light tap as the finger goes down: most buttons, cards, chips and tiles.
        case light
        /// Selection: tabs and segment-like picks.
        case selection
        /// None: the action plays its own (Feedback.play), or the control is a stepper that
        /// repeats.
        case none
    }

    var haptic: Haptic = .light
    /// Keeps the tint on the label, as `.borderless` did.
    var tinted = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(tinted ? AnyShapeStyle(.tint) : AnyShapeStyle(.foreground))
            .contentShape(.rect)
            .modifier(PressEffect(isPressed: configuration.isPressed, haptic: haptic))
    }
}

/// Scale and dim while pressed, and the press haptic. Shared by every button style in the app.
struct PressEffect: ViewModifier {
    let isPressed: Bool
    var haptic: PressableButtonStyle.Haptic = .light
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    static let scale = 0.97
    static let dim = 0.7
    static let duration = 0.12

    func body(content: Content) -> some View {
        content
            .scaleEffect(isPressed && !reduceMotion ? Self.scale : 1)
            .opacity(isPressed ? Self.dim : 1)
            .animation(.easeOut(duration: Self.duration), value: isPressed)
            .sensoryFeedback(trigger: isPressed) { _, pressed in
                guard pressed, isEnabled else { return nil }
                switch haptic {
                case .light: return .impact(weight: .light)
                case .selection: return .selection
                case .none: return nil
                }
            }
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    /// The app's default for a custom-drawn button: a card, tile, chip, row or icon.
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
    static func pressable(haptic: PressableButtonStyle.Haptic = .light, tinted: Bool = false) -> PressableButtonStyle {
        PressableButtonStyle(haptic: haptic, tinted: tinted)
    }
}
