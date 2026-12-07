import Foundation

/// Page title, icon and preview image of a link, as stored on the item (SPEC §4 "Link previews").
/// Image data is already downscaled for storage (`LinkImageProcessing`).
public struct LinkMetadata: Hashable, Sendable {
    public var title: String?
    public var iconData: Data?
    public var imageData: Data?

    public init(title: String? = nil, iconData: Data? = nil, imageData: Data? = nil) {
        self.title = title
        self.iconData = iconData
        self.imageData = imageData
    }

    public var isEmpty: Bool { title == nil && iconData == nil && imageData == nil }
}

/// Loads link metadata from the network. The live implementation is `LPLinkMetadataFetcher`;
/// tests use a stub so they never depend on the internet.
public protocol LinkMetadataFetching: Sendable {
    func fetch(_ url: URL) async throws -> LinkMetadata
}

public enum LinkMetadataError: Error, Equatable, Sendable {
    case timedOut
    case unsupportedURL
}
