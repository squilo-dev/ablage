import Foundation

/// One clipboard entry as stored in the `items` table.
///
/// Membership (SPEC §3): an item is in the history (`inHistory`) and/or in at most one pinboard (`pinboardID`).
public struct ClipItem: Identifiable, Hashable, Sendable {
    public let id: ItemID
    public var kind: ItemKind
    /// User-given title. `nil` means "show the type name" (see `displayTitle`).
    public var title: String?
    /// Plain text for preview and search: text content, URL, hex, file paths (one per line).
    /// Capped at `ContentClassifier.maxStoredTextLength`; use `ItemStore.plainText(of:)` for the full text.
    public var text: String
    public var isRichText: Bool
    /// Link URL (kind `.link`).
    public var url: URL?
    /// Fetched page title (link previews) or the title that came with the URL.
    public var linkTitle: String?
    public var linkIconRef: BlobRef?
    public var linkImageRef: BlobRef?
    /// When link metadata was last fetched. `nil` = not fetched yet.
    public var linkFetchedAt: Date?
    /// Normalised colour `#RRGGBB` (kind `.color`).
    public var colorHex: String?
    /// File URLs (kind `.file`).
    public var fileURLs: [URL]
    /// Original pixel size (kind `.image`).
    public var imageSize: PixelSize?
    /// PNG thumbnail, max 512 px (kind `.image`).
    public var thumbnailRef: BlobRef?
    /// Character count of the full plain text.
    public var charCount: Int
    /// Sum of all stored representation sizes.
    public var byteSize: Int
    /// Checksum of the normalised content, used for de-duplication.
    public var checksum: String
    public var sourceApp: SourceApp?
    public var createdAt: Date
    /// Sort key of the history (newest first). Bumped on re-copy.
    public var lastCopiedAt: Date
    public var updatedAt: Date
    /// Recognised text of images. `nil` = OCR not run yet, `""` = ran, nothing found.
    public var ocrText: String?
    public var inHistory: Bool
    public var pinboardID: PinboardID?
    /// Position inside the pinboard (ascending = left to right).
    public var pinboardOrder: Int?
    /// Paste `ZIDENTIFIER` for idempotent import.
    public var importSourceID: String?

    public var isPinned: Bool { pinboardID != nil }

    /// User title, or the German type name.
    public var displayTitle: String {
        if let title, !title.isEmpty { return title }
        return kind.displayName
    }

    /// Lists the item currently belongs to.
    public var lists: [ItemList] {
        var lists: [ItemList] = []
        if inHistory { lists.append(.history) }
        if let pinboardID { lists.append(.pinboard(pinboardID)) }
        return lists
    }

    public func belongs(to list: ItemList) -> Bool {
        switch list {
        case .history: inHistory
        case .pinboard(let id): pinboardID == id
        }
    }

    /// File names (last path components) for file items.
    public var fileNames: [String] { fileURLs.map(\.lastPathComponent) }
}
