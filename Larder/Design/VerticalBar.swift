import SwiftUI
import UIKit

/// Where the system puts the vertical bar (status bar, camera, tab bar) on an unfolded iPhone Duo:
/// the trailing edge in English (Apple HIG "Designing for iPhone Duo", LARD-145 correction).
/// `.none` on iOS before 27.1 and wherever there's no vertical bar.
enum VerticalBarEdge: Sendable, Equatable {
    case none, leading, trailing

    /// The edge our side rail goes on. With no system preference, trailing, as Apple's own apps do.
    var railEdge: HorizontalEdge { self == .leading ? .leading : .trailing }
}

private struct VerticalBarEdgeKey: UITraitBridgedEnvironmentKey {
    static let defaultValue: VerticalBarEdge = .none

    static func read(from traitCollection: UITraitCollection) -> VerticalBarEdge {
        guard #available(iOS 27.1, *) else { return .none }
        switch traitCollection.verticalBarEdge {
        case .leading: return .leading
        case .trailing: return .trailing
        default: return .none
        }
    }

    // Read only: the system decides the edge.
    static func write(to mutableTraits: inout any UIMutableTraits, value: VerticalBarEdge) {}
}

extension EnvironmentValues {
    /// The system's vertical bar edge, from the `verticalBarEdge` trait.
    var verticalBarEdge: VerticalBarEdge { self[VerticalBarEdgeKey.self] }
}

// MARK: Reserved regions

/// Reports how far down the camera (and anything else the system reserves) reaches inside the view
/// it's placed behind, so the rail's first tab starts below it. Uses UIView's reserved regions on
/// iOS 27.1 and later; 0 before that.
struct ReservedTopReader: UIViewRepresentable {
    let onChange: @MainActor (CGFloat) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onChange = onChange
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) { view.onChange = onChange }

    final class ProbeView: UIView {
        var onChange: (@MainActor (CGFloat) -> Void)?
        private var last: CGFloat = -1

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        private func report() {
            var bottom: CGFloat = 0
            if #available(iOS 27.1, *) {
                for region in reservedRegions(kind: .occlusion) where region.frame.intersects(bounds) {
                    bottom = max(bottom, region.frame.maxY)
                }
            }
            guard bottom != last else { return }
            last = bottom
            let value = bottom
            Task { @MainActor [weak self] in self?.onChange?(value) }
        }
    }
}

// MARK: Pinned primary action

extension ToolbarItemPlacement {
    /// A sheet's Done, Save or Log button. On iOS 27 it's pinned at the top of the vertical bar on
    /// an unfolded Duo (HIG), so it stays in reach; before that, the usual confirmation place.
    @MainActor static var pinnedConfirm: ToolbarItemPlacement {
        if #available(iOS 27.0, *) { .topBarPinnedTrailing } else { .confirmationAction }
    }
}
