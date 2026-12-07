import Foundation

public typealias ItemID = UUID
public typealias PinboardID = UUID

/// The five item kinds (SPEC §3).
public enum ItemKind: String, Sendable, Hashable, CaseIterable, Codable {
    case text
    case link
    case image
    case file
    case color

    /// German type name used as default card title ("Text", "Link", "Bild", "Datei", "Farbe").
    public var displayName: String {
        switch self {
        case .text: "Text"
        case .link: "Link"
        case .image: "Bild"
        case .file: "Datei"
        case .color: "Farbe"
        }
    }

    /// Text-like kinds are joined with newlines when several items are pasted at once.
    public var isTextLike: Bool {
        switch self {
        case .text, .link, .color: true
        case .image, .file: false
        }
    }
}

/// Pixel dimensions of an image.
public struct PixelSize: Hashable, Sendable, Codable {
    public var width: Int
    public var height: Int
    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// The app that was frontmost when something was copied.
public struct SourceApp: Hashable, Sendable, Codable {
    public var bundleID: String
    public var name: String
    /// Bundle location, used to load the icon. Not persisted on the item.
    public var bundleURL: URL?

    public init(bundleID: String, name: String, bundleURL: URL? = nil) {
        self.bundleID = bundleID
        self.name = name
        self.bundleURL = bundleURL
    }
}
