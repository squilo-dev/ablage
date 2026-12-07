import Foundation

extension ItemStore {
    /// A re-copy of content that is already stored behaves like new content (Paste 6.6.7/7.1): besides moving to
    /// the front, the item takes the representations, rich-text flag, text and source app of the newest copy.
    /// Not for imports or copies older than the item, and not for pinned items: their content stays as the user
    /// pinned (and possibly edited) it.
    static func recopyReplacesContent(of existing: ClipItem, incomingAt: Date, options: InsertOptions) -> Bool {
        options.importSourceID == nil && existing.pinboardID == nil && incomingAt >= existing.lastCopiedAt
    }

    /// Replaces content and source of `id` with the newest copy. Keeps id, title, list membership, OCR text and
    /// fetched link metadata (same checksum: same text, URL, image or files). A nil source keeps the old one.
    /// `updated_at` changes so cards reload rich text and thumbnails. Runs inside the caller's transaction.
    func takeOverRecopy(_ prepared: PreparedContent, source: SourceApp?, into id: ItemID, at timestamp: Date) throws {
        let c = prepared.classification
        try db.run("""
            UPDATE items SET text = ?, is_rich_text = ?, char_count = ?, byte_size = ?,
                link_title = COALESCE(link_title, ?), image_width = COALESCE(?, image_width),
                image_height = COALESCE(?, image_height), thumbnail_ref = COALESCE(?, thumbnail_ref), updated_at = ?
            WHERE id = ?
            """, [
                .text(c.text), .bool(c.isRichText), .int(c.charCount), .int(prepared.byteSize),
                .optional(c.linkTitle), .optional(prepared.imageSize?.width), .optional(prepared.imageSize?.height),
                .optional(prepared.thumbnailRef?.rawValue), .date(timestamp), .text(id.uuidString),
            ])
        if let source {
            try db.run("UPDATE items SET app_bundle_id = ?, app_name = ? WHERE id = ?",
                       [.text(source.bundleID), .text(source.name), .text(id.uuidString)])
        }
        try db.run("DELETE FROM representations WHERE item_id = ?", [.text(id.uuidString)])
        try insertRepresentations(prepared.representations, for: id)
    }
}
