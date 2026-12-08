import SwiftUI

/// A screen's title block with its buttons beside it. At accessibility text sizes the buttons
/// move under the title, so neither the title nor the buttons get squeezed into a sliver.
struct ScreenHeader<Title: View, Actions: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var title: Title
    @ViewBuilder var actions: Actions

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) {
                title
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) { actions }
            }
        } else {
            HStack(alignment: .center, spacing: 10) {
                title
                Spacer(minLength: 0)
                actions
            }
        }
    }
}

/// The round icon button used in screen headers. Grows with the text size, never below 44 pt.
struct HeaderIcon: View {
    let systemName: String
    @ScaledMetric(relativeTo: .title3) private var size = 44.0

    var body: some View {
        Image(systemName: systemName)
            .font(.dm(.title3))
            .foregroundStyle(.ink)
            .frame(width: max(size, 44), height: max(size, 44))
            .background(Color.surface, in: .circle)
    }
}

#Preview("Header · AX5") {
    ScreenHeader {
        VStack(alignment: .leading, spacing: 2) {
            Text("Tuesday · dinner for 2").font(.dm(.subheadline)).foregroundStyle(.muted)
            Text("Larder").font(.larderTitle).foregroundStyle(.ink)
        }
    } actions: {
        Label("Scan", systemImage: "camera.viewfinder")
        HeaderIcon(systemName: "gearshape")
    }
    .padding()
    .background(Color.bg)
    .dynamicTypeSize(.accessibility5)
}

/// A row that lays its pieces side by side, and stacks them (leading-aligned) at accessibility
/// text sizes, where side by side would squeeze each piece into a few letters per line.
struct AdaptiveStack<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var alignment: VerticalAlignment = .center
    var spacing: CGFloat? = nil
    @ViewBuilder var content: Content

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        layout { content }
    }
}
