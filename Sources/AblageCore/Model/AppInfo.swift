import Foundation

/// Cached information about a source app (`apps` table).
public struct AppInfo: Hashable, Sendable {
    public var bundleID: String
    public var name: String
    /// App icon as PNG (128 × 128 px).
    public var iconPNG: Data?
    /// Card header colour `#RRGGBB` (dominant saturated colour of the icon). `nil` = neutral.
    public var headerColorHex: String?
    public var updatedAt: Date

    public init(bundleID: String, name: String, iconPNG: Data? = nil, headerColorHex: String? = nil, updatedAt: Date = Date()) {
        self.bundleID = bundleID
        self.name = name
        self.iconPNG = iconPNG
        self.headerColorHex = headerColorHex
        self.updatedAt = updatedAt
    }
}
