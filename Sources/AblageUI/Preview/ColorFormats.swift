import AblageCore
import Foundation

/// Colour notations shown in the colour preview, each with a copy button.
enum ColorFormat: String, CaseIterable, Identifiable, Sendable {
    case hex = "HEX"
    case rgb = "RGB"
    case hsl = "HSL"

    var id: String { rawValue }

    /// "#FF6B35", "rgb(255, 107, 53)", "hsl(16, 100%, 60%)"
    func string(for color: RGB) -> String {
        switch self {
        case .hex:
            return color.hex
        case .rgb:
            return "rgb(\(Self.byte(color.red)), \(Self.byte(color.green)), \(Self.byte(color.blue)))"
        case .hsl:
            let hsl = Self.hsl(color)
            return "hsl(\(Int(hsl.hue.rounded()) % 360), \(Int((hsl.saturation * 100).rounded()))%, \(Int((hsl.lightness * 100).rounded()))%)"
        }
    }

    static func byte(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }

    /// Hue in degrees (0..<360), saturation and lightness 0...1, computed from the 8-bit values.
    static func hsl(_ color: RGB) -> (hue: Double, saturation: Double, lightness: Double) {
        let r = Double(byte(color.red)) / 255, g = Double(byte(color.green)) / 255, b = Double(byte(color.blue)) / 255
        let maxC = max(r, g, b), minC = min(r, g, b)
        let lightness = (maxC + minC) / 2
        let delta = maxC - minC
        guard delta > 0 else { return (0, 0, lightness) }
        let saturation = delta / (1 - abs(2 * lightness - 1))
        var hue: Double
        switch maxC {
        case r: hue = (g - b) / delta
        case g: hue = (b - r) / delta + 2
        default: hue = (r - g) / delta + 4
        }
        hue *= 60
        if hue < 0 { hue += 360 }
        return (hue, min(saturation, 1), lightness)
    }
}
