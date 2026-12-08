import SwiftUI
import UIKit

// Colours come from Assets.xcassets (tokens in docs/design.md) through Xcode's
// generated asset symbols, e.g. `Color.bg` or `.foregroundStyle(.muted)`.

/// Style C type (LARD-135): DM Serif Display for display headings, DM Sans for everything else.
/// Both are bundled (SIL Open Font License, licences in Resources/Fonts). Every size is relative to
/// a text style, so Dynamic Type keeps working.
extension Font {
    static let sansFamily = "DM Sans"
    static let serifFamily = "DM Serif Display"

    /// Body type in DM Sans at the text style's size. Headline keeps its semibold.
    static func dm(_ style: Font.TextStyle) -> Font {
        let font = Font.custom(sansFamily, size: style.basePointSize, relativeTo: style)
        return style == .headline ? font.weight(.semibold) : font
    }

    /// Display type in DM Serif Display (one weight; it carries its own heft).
    static func serif(_ style: Font.TextStyle) -> Font {
        .custom(serifFamily, size: style.basePointSize, relativeTo: style)
    }

    static let larderTitle = serif(.largeTitle)
    static let larderSection = serif(.title3)
}

extension Font.TextStyle {
    /// Apple's default (Large) sizes, which `relativeTo:` scales from.
    var basePointSize: CGFloat {
        switch self {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline: 17
        case .subheadline: 15
        case .body: 17
        case .callout: 16
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        case .extraLargeTitle: 36
        case .extraLargeTitle2: 28
        @unknown default: 17
        }
    }
}

enum StyleC {
    /// Card corners and the ink border that style C puts round cards and buttons.
    nonisolated static let radius: CGFloat = 8
    nonisolated static let border: CGFloat = 1.5

    /// Navigation bar titles in the display serif, set once at launch.
    @MainActor static func applyBarAppearance() {
        let large = UIFontMetrics(forTextStyle: .largeTitle)
            .scaledFont(for: UIFont(name: "DMSerifDisplay-Regular", size: 34) ?? .preferredFont(forTextStyle: .largeTitle))
        let inline = UIFontMetrics(forTextStyle: .headline)
            .scaledFont(for: UIFont(name: "DMSerifDisplay-Regular", size: 19) ?? .preferredFont(forTextStyle: .headline))
        let bar = UINavigationBar.appearance()
        bar.largeTitleTextAttributes = [.font: large, .foregroundColor: UIColor(named: "ink") ?? .label]
        bar.titleTextAttributes = [.font: inline, .foregroundColor: UIColor(named: "ink") ?? .label]
    }
}
