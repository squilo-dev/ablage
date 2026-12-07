import Foundation

/// Column list and row mapping for `items`, shared by the store and the search engine.
enum ItemRows {
    static let columns = [
        "id", "kind", "title", "text", "is_rich_text", "url", "link_title", "link_icon_ref", "link_image_ref",
        "link_fetched_at", "color", "file_urls", "image_width", "image_height", "thumbnail_ref", "char_count",
        "byte_size", "checksum", "app_bundle_id", "app_name", "created_at", "last_copied_at", "updated_at",
        "ocr_text", "in_history", "pinboard_id", "pinboard_order", "import_source_id",
    ]

    /// `id, kind, …` for `SELECT … FROM items`.
    static let select = columns.joined(separator: ", ")

    /// `items.id, items.kind, …` for joins.
    static let selectQualified = columns.map { "items.\($0)" }.joined(separator: ", ")

    /// Rows that are in a list. A row in no list is a deleted item: invisible, kept only while an undo token
    /// refers to it, then removed by the sweep (`ItemStore+Delete`).
    static let live = "(in_history = 1 OR pinboard_id IS NOT NULL)"

    static func item(from row: Row) -> ClipItem? {
        guard let idString = row.string(0), let id = UUID(uuidString: idString) else { return nil }
        let kind = row.string(1).flatMap(ItemKind.init(rawValue:)) ?? .text
        var imageSize: PixelSize?
        if !row.isNull(12), !row.isNull(13) {
            imageSize = PixelSize(width: row.int(12), height: row.int(13))
        }
        var source: SourceApp?
        if let bundleID = row.string(18) {
            source = SourceApp(bundleID: bundleID, name: row.string(19) ?? bundleID)
        }
        return ClipItem(
            id: id,
            kind: kind,
            title: row.string(2),
            text: row.string(3) ?? "",
            isRichText: row.bool(4),
            url: row.string(5).flatMap(URL.init(string:)),
            linkTitle: row.string(6),
            linkIconRef: row.string(7).map(BlobRef.init(rawValue:)),
            linkImageRef: row.string(8).map(BlobRef.init(rawValue:)),
            linkFetchedAt: row.date(9),
            colorHex: row.string(10),
            fileURLs: decodeURLs(row.string(11)),
            imageSize: imageSize,
            thumbnailRef: row.string(14).map(BlobRef.init(rawValue:)),
            charCount: row.int(15),
            byteSize: row.int(16),
            checksum: row.string(17) ?? "",
            sourceApp: source,
            createdAt: row.date(20) ?? .distantPast,
            lastCopiedAt: row.date(21) ?? .distantPast,
            updatedAt: row.date(22) ?? .distantPast,
            ocrText: row.string(23),
            inHistory: row.bool(24),
            pinboardID: row.string(25).flatMap(UUID.init(uuidString:)),
            pinboardOrder: row.isNull(26) ? nil : row.int(26),
            importSourceID: row.string(27)
        )
    }

    /// File URLs are stored one absolute URL string per line.
    static func encodeURLs(_ urls: [URL]) -> String? {
        urls.isEmpty ? nil : urls.map(\.absoluteString).joined(separator: "\n")
    }

    static func decodeURLs(_ string: String?) -> [URL] {
        guard let string, !string.isEmpty else { return [] }
        return string.split(separator: "\n").compactMap { URL(string: String($0)) }
    }

    static func fileNames(_ urls: [URL]) -> String? {
        urls.isEmpty ? nil : urls.map(\.lastPathComponent).joined(separator: "\n")
    }
}

/// List membership of one item before a deletion (what undo puts back).
struct ItemMembership: Sendable, Hashable {
    let id: ItemID
    let inHistory: Bool
    let pinboardID: PinboardID?
    let pinboardOrder: Int?
}

/// Restores deleted items. Returned by `ItemStore.delete(_:from:)`; pass to `ItemStore.undo(_:)`.
///
/// A deletion only changes list membership, so the token holds no content: rows that end up in no list stay
/// in the database (invisible) while a token refers to them, and the sweep deletes them afterwards.
public struct DeletionUndo: Identifiable, Hashable, Sendable {
    public let id: UUID
    /// Items affected by the deletion (deleted or removed from a list).
    public let itemIDs: [ItemID]
    let memberships: [ItemMembership]
    let createdAt: Date

    init(memberships: [ItemMembership], createdAt: Date) {
        self.id = UUID()
        self.itemIDs = memberships.map(\.id)
        self.memberships = memberships
        self.createdAt = createdAt
    }
}
