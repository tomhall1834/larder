import SwiftUI

// Colours come from Assets.xcassets (tokens in docs/design.md) through Xcode's
// generated asset symbols, e.g. `Color.bg` or `.foregroundStyle(.muted)`.

extension Font {
    // Headings: the design uses Manrope ExtraBold. Until it's bundled, the
    // system rounded font is the agreed fallback (docs/design.md).
    // Text styles keep Dynamic Type working.
    static let larderTitle = Font.system(.largeTitle, design: .rounded, weight: .heavy)
    static let larderSection = Font.system(.title3, design: .rounded, weight: .heavy)
}
