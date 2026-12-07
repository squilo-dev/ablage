import Foundation

/// A named, coloured list of pinned items.
public struct Pinboard: Identifiable, Hashable, Sendable {
    public let id: PinboardID
    public var name: String
    public var color: PinboardColor
    /// Tab order (ascending).
    public var sortOrder: Int
    public var createdAt: Date
    public var importSourceID: String?

    public init(
        id: PinboardID = UUID(),
        name: String,
        color: PinboardColor,
        sortOrder: Int,
        createdAt: Date = Date(),
        importSourceID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.importSourceID = importSourceID
    }
}

/// Preset pinboard palette (macOS system colours, pink as an own rose). The UI maps each case to a dynamic colour.
public enum PinboardColor: String, Sendable, Hashable, CaseIterable, Codable {
    case red, orange, yellow, green, teal, blue, purple, pink, gray

    public var displayName: String {
        switch self {
        case .red: "Rot"
        case .orange: "Orange"
        case .yellow: "Gelb"
        case .green: "Grün"
        case .teal: "Türkis"
        case .blue: "Blau"
        case .purple: "Lila"
        case .pink: "Pink"
        case .gray: "Grau"
        }
    }

    /// Approximate sRGB value of the light-mode colour, for matching imported colours.
    public var referenceHex: String {
        switch self {
        case .red: "#FF3B30"
        case .orange: "#FF9500"
        case .yellow: "#FFCC00"
        case .green: "#34C759"
        case .teal: "#30B0C7"
        case .blue: "#007AFF"
        case .purple: "#AF52DE"
        case .pink: "#FF8DBB"
        case .gray: "#8E8E93"
        }
    }

    /// The palette colour closest to `hex` (`#RRGGBB`), e.g. for colours imported from Paste.
    public static func closest(toHex hex: String) -> PinboardColor {
        guard let target = RGB(hex: hex) else { return .blue }
        return allCases.min { a, b in
            (RGB(hex: a.referenceHex)?.distance(to: target) ?? .infinity)
                < (RGB(hex: b.referenceHex)?.distance(to: target) ?? .infinity)
        } ?? .blue
    }

    /// Next colour for a new pinboard, cycling through the palette.
    public static func suggested(forIndex index: Int) -> PinboardColor {
        allCases[((index % allCases.count) + allCases.count) % allCases.count]
    }
}

/// Small sRGB helper shared by colour parsing code.
public struct RGB: Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Parses `#RRGGBB` or `RRGGBB`.
    public init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let value = UInt32(s, radix: 16) else { return nil }
        red = Double((value >> 16) & 0xFF) / 255
        green = Double((value >> 8) & 0xFF) / 255
        blue = Double(value & 0xFF) / 255
    }

    /// `#RRGGBB`, uppercase.
    public var hex: String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    /// "Redmean" colour distance (cheap approximation of perceived difference).
    func distance(to other: RGB) -> Double {
        let meanRed = (red + other.red) / 2
        let dr = red - other.red, dg = green - other.green, db = blue - other.blue
        return (2 + meanRed) * dr * dr + 4 * dg * dg + (3 - meanRed) * db * db
    }
}
