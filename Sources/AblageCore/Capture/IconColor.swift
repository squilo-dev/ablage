import CoreGraphics
import Foundation

/// Dominant saturated colour of an app icon, used as the card header colour. Thread-safe.
public enum IconColor {
    /// `#RRGGBB` of the most common saturated hue, or nil for grey/monochrome icons.
    public static func dominantColorHex(of image: CGImage) -> String? {
        let side = 32
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let buffer = context.data else { return nil }
        let pixels = buffer.bindMemory(to: UInt8.self, capacity: side * side * 4)

        let binCount = 36
        var weight = [Double](repeating: 0, count: binCount)
        var red = weight, green = weight, blue = weight
        var opaque = 0.0

        for i in 0..<(side * side) {
            let alpha = Double(pixels[i * 4 + 3]) / 255
            guard alpha > 0.5 else { continue }
            opaque += 1
            let r = Double(pixels[i * 4]) / 255 / alpha
            let g = Double(pixels[i * 4 + 1]) / 255 / alpha
            let b = Double(pixels[i * 4 + 2]) / 255 / alpha
            let maxC = max(r, g, b), minC = min(r, g, b)
            guard maxC > 0.25 else { continue }
            let saturation = (maxC - minC) / maxC
            guard saturation > 0.3 else { continue }
            let hue = Self.hue(r: r, g: g, b: b, maxC: maxC, minC: minC)
            let bin = min(Int(hue * Double(binCount)), binCount - 1)
            let w = saturation * maxC * alpha
            weight[bin] += w
            red[bin] += r * w
            green[bin] += g * w
            blue[bin] += b * w
        }

        guard opaque > 0 else { return nil }
        // Best window of three neighbouring hue bins.
        var bestCenter = 0
        var bestWeight = 0.0
        for center in 0..<binCount {
            let window = [(center + binCount - 1) % binCount, center, (center + 1) % binCount]
            let total = window.reduce(0) { $0 + weight[$1] }
            if total > bestWeight {
                bestWeight = total
                bestCenter = center
            }
        }
        // Require a meaningful share of the icon to be saturated.
        guard bestWeight >= opaque * 0.06 else { return nil }
        let window = [(bestCenter + binCount - 1) % binCount, bestCenter, (bestCenter + 1) % binCount]
        let total = window.reduce(0) { $0 + weight[$1] }
        let rgb = RGB(
            red: window.reduce(0) { $0 + red[$1] } / total,
            green: window.reduce(0) { $0 + green[$1] } / total,
            blue: window.reduce(0) { $0 + blue[$1] } / total
        )
        return rgb.hex
    }

    static func hue(r: Double, g: Double, b: Double, maxC: Double, minC: Double) -> Double {
        let delta = maxC - minC
        guard delta > 0 else { return 0 }
        var h: Double
        if maxC == r {
            h = (g - b) / delta
        } else if maxC == g {
            h = 2 + (b - r) / delta
        } else {
            h = 4 + (r - g) / delta
        }
        h /= 6
        if h < 0 { h += 1 }
        return h
    }
}
