import SwiftUI

/// The fixed column beside a list on the unfolded Duo (Tommy, 21/12): one scrolling list per screen,
/// with this panel beside it holding the screen's tools and summary. It doesn't scroll, so there's
/// never two lanes to scroll. Keep what goes in it short.
struct SidePanel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(Color.line).frame(width: StyleC.border)
            VStack(alignment: .leading, spacing: 12) {
                content
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .frame(width: SidePanelMetrics.width - StyleC.border, alignment: .topLeading)
            .frame(maxHeight: .infinity, alignment: .top)
            .clipped()
        }
        .background(Color.bg)
    }
}

/// A small caption heading inside a side panel.
struct SidePanelHeading: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.dm(.caption).weight(.semibold))
            .foregroundStyle(.muted)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The panel's width, so the list beside it can leave room.
enum SidePanelMetrics {
    static let width: CGFloat = 300
}
