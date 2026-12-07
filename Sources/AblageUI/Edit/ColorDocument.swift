import AblageCore
import AppKit
import Observation

/// Hue, saturation and brightness (HSV), each 0…1, in sRGB.
public struct HSB: Equatable, Sendable {
    public var hue: Double
    public var saturation: Double
    public var brightness: Double

    public init(hue: Double, saturation: Double, brightness: Double) {
        self.hue = hue
        self.saturation = saturation
        self.brightness = brightness
    }

    public init(_ rgb: RGB) {
        let maxC = max(rgb.red, rgb.green, rgb.blue)
        let minC = min(rgb.red, rgb.green, rgb.blue)
        let delta = maxC - minC
        var hue = 0.0
        if delta > 0 {
            if maxC == rgb.red {
                hue = (rgb.green - rgb.blue) / delta
            } else if maxC == rgb.green {
                hue = 2 + (rgb.blue - rgb.red) / delta
            } else {
                hue = 4 + (rgb.red - rgb.green) / delta
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        self.init(hue: hue, saturation: maxC > 0 ? delta / maxC : 0, brightness: maxC)
    }

    public var rgb: RGB {
        let h = (hue - floor(hue)) * 6
        let s = min(max(saturation, 0), 1)
        let v = min(max(brightness, 0), 1)
        let c = v * s
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let m = v - c
        let (r, g, b): (Double, Double, Double) = switch Int(h) {
        case 0: (c, x, 0)
        case 1: (x, c, 0)
        case 2: (0, c, x)
        case 3: (0, x, c)
        case 4: (x, 0, c)
        default: (c, 0, x)
        }
        return RGB(red: r + m, green: g + m, blue: b + m)
    }
}

/// Content of "Farbe bearbeiten": the colour as HSB (keeps the hue while grey) plus the hex field text.
@MainActor
@Observable
public final class ColorDocument {
    public private(set) var hsb: HSB
    /// Text of the hex field. Valid input updates the colour; the colour updates the field.
    public var hexText: String {
        didSet { hexTextDidChange() }
    }
    @ObservationIgnored public let originalHex: String
    @ObservationIgnored private var updatingText = false

    public init(hex: String) {
        let rgb = RGB(hex: hex) ?? RGB(red: 0, green: 0, blue: 0)
        originalHex = rgb.hex
        hsb = HSB(rgb)
        hexText = rgb.hex
    }

    public convenience init(_ item: ClipItem) {
        self.init(hex: item.colorHex ?? item.text)
    }

    /// `#RRGGBB` of the current colour.
    public var hex: String { hsb.rgb.hex }
    public var rgb: RGB { hsb.rgb }

    public var hasChanges: Bool { hex != originalHex }

    /// False while the hex field holds something that is not a colour.
    public var isValid: Bool { RGB(hex: hexText) != nil }

    public func setHSB(_ value: HSB) {
        hsb = HSB(hue: min(max(value.hue, 0), 1), saturation: min(max(value.saturation, 0), 1),
                  brightness: min(max(value.brightness, 0), 1))
        syncText()
    }

    public func setRGB(_ value: RGB) {
        var next = HSB(value)
        // Greys have no hue: keep the current one so the hue slider does not jump.
        if next.saturation == 0 || next.brightness == 0 { next.hue = hsb.hue }
        if next.brightness == 0 { next.saturation = hsb.saturation }
        hsb = next
        syncText()
    }

    public func setColor(_ color: NSColor) {
        guard let srgb = color.usingColorSpace(.sRGB) else { return }
        setRGB(RGB(red: Double(srgb.redComponent), green: Double(srgb.greenComponent), blue: Double(srgb.blueComponent)))
    }

    /// Restores the field after invalid input (leaving the field).
    public func commitHexText() {
        if !isValid { syncText() }
    }

    private func hexTextDidChange() {
        guard !updatingText, let rgb = RGB(hex: hexText), rgb.hex != hex else { return }
        updatingText = true
        setRGB(rgb)
        updatingText = false
    }

    private func syncText() {
        guard !updatingText else { return }
        updatingText = true
        hexText = hex
        updatingText = false
    }
}
