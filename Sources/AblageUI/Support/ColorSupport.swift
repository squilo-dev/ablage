import AblageCore
import AppKit
import SwiftUI

extension RGB {
    /// Relative luminance (sRGB, linearised), 0 = black, 1 = white.
    var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// True when black text reads better than white text on this colour.
    var prefersDarkText: Bool { luminance > 0.42 }

    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
    var color: Color { Color(nsColor: nsColor) }

    /// "255, 107, 53"
    var rgbDescription: String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return "\(byte(red)), \(byte(green)), \(byte(blue))"
    }
}

extension PinboardColor {
    /// The dynamic colour of this palette entry: system colours, except pink. `systemPink` is a red-pink that looks
    /// almost like `systemRed` (light and dark), so pink is a lighter rose, chosen so that its closest neighbours
    /// (purple, red, gray) are as far away as red from orange (CIEDE2000 about 25).
    public var nsColor: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .teal: .systemTeal
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .pink: Self.pink
        case .gray: .systemGray
        }
    }

    private static let pink = NSColor(name: "local.ablage.pinboard.pink") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 1.0, green: 0.600, blue: 0.769, alpha: 1)   // #FF99C4
            : NSColor(srgbRed: 1.0, green: 0.553, blue: 0.733, alpha: 1)   // #FF8DBB
    }

    public var color: Color { Color(nsColor: nsColor) }
}

/// Colours of a card header band (SPEC §5): the source app's header colour, or a neutral grey.
struct HeaderColors: Equatable {
    var background: Color
    var foreground: Color
    var secondary: Color

    static func forApp(hex: String?) -> HeaderColors {
        guard let hex, let rgb = RGB(hex: hex) else { return .neutral }
        let dark = rgb.prefersDarkText
        return HeaderColors(
            background: rgb.color,
            foreground: dark ? Color.black.opacity(0.85) : .white,
            secondary: dark ? Color.black.opacity(0.6) : Color.white.opacity(0.8)
        )
    }

    static let neutral = HeaderColors(
        background: Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.36, green: 0.37, blue: 0.40, alpha: 1)
                : NSColor(srgbRed: 0.55, green: 0.56, blue: 0.60, alpha: 1)
        }),
        foreground: .white,
        secondary: Color.white.opacity(0.8)
    )
}
