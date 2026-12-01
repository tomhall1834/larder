import AppKit
import ImageIO
import UniformTypeIdentifiers
// Placeholder app icon (LA-9): a storage jar, in Larder's colours. Design may replace it later.
// usage: swift tools/draw-placeholder-icon.swift <out.png> <light|dark|watch>
//   light: white jar on the accent blue (the iPhone icon)
//   dark:  accent jar on the dark hero colour (the iPhone dark-mode icon)
//   watch: as light, with the jar kept inside the circle watchOS crops to
// Drawn into an RGB context with no alpha channel, as App Store icons must be.
let out = CommandLine.arguments[1], style = CommandLine.arguments[2]
func c(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}
// From Assets.xcassets: accent (light / dark), accenttint, hero (dark).
let accent = c(0x2B59C3), accentDark = c(0x3B6BDB), tint = c(0xEAF0FC), hero = c(0x2A2826), white = c(0xFFFFFF)
let dark = style == "dark"
let background = dark ? hero : accent, jar = dark ? accentDark : white
let lid = dark ? tint : c(0xC9D7F5), label = dark ? hero : accent

let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
background.setFill(); NSRect(x: 0, y: 0, width: 1024, height: 1024).fill()

// The Watch crops to a circle, so the jar is drawn smaller there.
let s = style == "watch" ? 0.78 : 1.0
func r(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> NSRect {
    NSRect(x: 512 + (x - 512) * s, y: 512 + (y - 512) * s, width: w * s, height: h * s)
}
func fill(_ rect: NSRect, radius: Double, _ colour: NSColor) {
    colour.setFill(); NSBezierPath(roundedRect: rect, xRadius: radius * s, yRadius: radius * s).fill()
}
fill(r(292, 196, 440, 520), radius: 110, jar)          // body
fill(r(352, 700, 320, 60), radius: 24, jar)            // neck
fill(r(322, 744, 380, 100), radius: 36, lid)           // lid
fill(r(352, 372, 320, 170), radius: 34, label)         // label
fill(r(402, 470, 220, 26), radius: 13, jar)            // label lines
fill(r(402, 418, 150, 26), radius: 13, jar)

NSGraphicsContext.current = nil
let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, context.makeImage()!, nil)
precondition(CGImageDestinationFinalize(destination), "Couldn't write \(out)")
