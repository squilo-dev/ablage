import Foundation

/// Options for `ItemStore.insert`. Defaults fit a fresh capture into the history.
public struct InsertOptions: Sendable, Hashable {
    /// Fixed id (import, tests). `nil` creates a new UUID.
    public var id: ItemID?
    public var source: SourceApp?
    public var title: String?
    /// Defaults to now.
    public var createdAt: Date?
    /// Defaults to `createdAt` or now.
    public var lastCopiedAt: Date?
    /// Put the item into the history. If false and no pinboard is given, it is forced to true.
    public var inHistory: Bool
    /// Pin the new (or de-duplicated) item to this pinboard.
    public var pinboardID: PinboardID?
    /// Paste `ZIDENTIFIER`. If an item with this id exists, nothing is inserted (`.alreadyImported`).
    public var importSourceID: String?
    /// Merge with an existing item of the same checksum instead of creating a duplicate.
    public var deduplicate: Bool
    /// Known OCR text (import). Leave `nil` to let OCR run.
    public var ocrText: String?

    public init(
        id: ItemID? = nil,
        source: SourceApp? = nil,
        title: String? = nil,
        createdAt: Date? = nil,
        lastCopiedAt: Date? = nil,
        inHistory: Bool = true,
        pinboardID: PinboardID? = nil,
        importSourceID: String? = nil,
        deduplicate: Bool = true,
        ocrText: String? = nil
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.createdAt = createdAt
        self.lastCopiedAt = lastCopiedAt
        self.inHistory = inHistory
        self.pinboardID = pinboardID
        self.importSourceID = importSourceID
        self.deduplicate = deduplicate
        self.ocrText = ocrText
    }
}

public enum InsertResult: Hashable, Sendable {
    /// A new item was created.
    case inserted(ClipItem)
    /// Same content existed: it was moved to the front of the history (and pinned if requested).
    case bumped(ClipItem)
    /// An item with the same `importSourceID` already exists; nothing changed.
    case alreadyImported(ClipItem)

    public var item: ClipItem {
        switch self {
        case .inserted(let item), .bumped(let item), .alreadyImported(let item): item
        }
    }

    public var isNew: Bool {
        if case .inserted = self { return true }
        return false
    }
}

extension ItemStore {
    // MARK: Insert

    /// Classifies, stores blobs and thumbnail off the main actor, then inserts (or de-duplicates).
    @discardableResult
    public func insert(_ snapshot: PasteboardSnapshot, options: InsertOptions = InsertOptions()) async throws -> InsertResult {
        if let sourceID = options.importSourceID, let existing = item(importSourceID: sourceID) {
            return .alreadyImported(existing)
        }
        let prepared = try await preparer.prepare(snapshot)
        return try insert(prepared, options: options)
    }

    /// Inserts already prepared content (or de-duplicates it, see `InsertOptions.deduplicate`).
    /// Releases the blob leases of `prepared` in any case.
    @discardableResult
    public func insert(_ prepared: PreparedContent, options: InsertOptions = InsertOptions()) throws -> InsertResult {
        defer { blobStore.release(prepared.leases) }
        if let sourceID = options.importSourceID, let existing = item(importSourceID: sourceID) {
            return .alreadyImported(existing)
        }
        if let pinboardID = options.pinboardID, pinboard(pinboardID) == nil {
            throw ItemStoreError.pinboardNotFound(pinboardID)
        }
        let c = prepared.classification
        let timestamp = now()

        if options.deduplicate, let existing = firstItem(checksum: c.checksum) {
            let incomingAt = options.lastCopiedAt ?? options.createdAt ?? timestamp
            let copiedAt = max(existing.lastCopiedAt, incomingAt)
            let addToHistory = options.inHistory || options.pinboardID == nil
            try db.transaction {
                try db.run(
                    "UPDATE items SET last_copied_at = ?, in_history = MAX(in_history, ?) WHERE id = ?",
                    [.date(copiedAt), .bool(addToHistory), .text(existing.id.uuidString)]
                )
                if Self.recopyReplacesContent(of: existing, incomingAt: incomingAt, options: options) {
                    try takeOverRecopy(prepared, source: options.source, into: existing.id, at: timestamp)
                }
                // Merged imports keep their source id (idempotent re-import) and title if the item had none.
                if let sourceID = options.importSourceID, existing.importSourceID == nil {
                    try db.run("UPDATE items SET import_source_id = ? WHERE id = ?", [.text(sourceID), .text(existing.id.uuidString)])
                }
                if let title = options.title?.trimmed.nilIfEmpty, existing.title == nil {
                    try db.run("UPDATE items SET title = ? WHERE id = ?", [.text(title), .text(existing.id.uuidString)])
                }
                if let pinboardID = options.pinboardID, existing.pinboardID != pinboardID {
                    try pinRows([existing.id], to: pinboardID)
                }
            }
            notify(.bumped, [existing.id])
            return .bumped(item(existing.id) ?? existing)
        }

        let id = options.id ?? UUID()
        let createdAt = options.createdAt ?? timestamp
        let lastCopiedAt = options.lastCopiedAt ?? createdAt
        let inHistory = options.inHistory || options.pinboardID == nil
        let title = options.title?.trimmed.nilIfEmpty

        try db.transaction {
            try db.run("""
                INSERT INTO items (
                    id, kind, title, text, is_rich_text, url, link_title, color, file_urls, file_names,
                    image_width, image_height, thumbnail_ref, char_count, byte_size, checksum,
                    app_bundle_id, app_name, created_at, last_copied_at, updated_at, ocr_text,
                    in_history, import_source_id
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, [
                    .text(id.uuidString), .text(c.kind.rawValue), .optional(title), .text(c.text),
                    .bool(c.isRichText), .optional(c.url?.absoluteString), .optional(c.linkTitle),
                    .optional(c.colorHex), .optional(ItemRows.encodeURLs(c.fileURLs)),
                    .optional(ItemRows.fileNames(c.fileURLs)),
                    .optional(prepared.imageSize?.width), .optional(prepared.imageSize?.height),
                    .optional(prepared.thumbnailRef?.rawValue), .int(c.charCount), .int(prepared.byteSize),
                    .text(c.checksum), .optional(options.source?.bundleID), .optional(options.source?.name),
                    .date(createdAt), .date(lastCopiedAt), .date(timestamp), .optional(options.ocrText),
                    .bool(inHistory), .optional(options.importSourceID),
                ])
            try insertRepresentations(prepared.representations, for: id)
            if let pinboardID = options.pinboardID {
                try pinRows([id], to: pinboardID)
            }
        }
        notify(.inserted, [id])
        guard let inserted = item(id) else { throw ItemStoreError.itemNotFound(id) }
        return .inserted(inserted)
    }

    func insertRepresentations(_ representations: [StoredRepresentation], for id: ItemID) throws {
        for rep in representations {
            var data = SQLValue.null
            var blob = SQLValue.null
            switch rep.storage {
            case .inline(let payload): data = .blob(payload)
            case .blob(let ref): blob = .text(ref.rawValue)
            }
            try db.run(
                "INSERT INTO representations (item_id, item_index, position, type, size, data, blob_ref) VALUES (?, ?, ?, ?, ?, ?, ?)",
                [.text(id.uuidString), .int(rep.itemIndex), .int(rep.position), .text(rep.type), .int(rep.size), data, blob]
            )
        }
    }

    /// The newest item with this checksum. Deleted items do not count: copying deleted content again creates
    /// a new item (undo then merges the deleted one into it, see `undo(_:)`).
    func firstItem(checksum: String) -> ClipItem? {
        do {
            return try db.queryFirst(
                "SELECT \(ItemRows.select) FROM items WHERE checksum = ? AND \(ItemRows.live) ORDER BY last_copied_at DESC LIMIT 1",
                [.text(checksum)], map: ItemRows.item(from:)
            ) ?? nil
        } catch {
            logError(error, "firstItem(checksum:)")
            return nil
        }
    }

    // MARK: Bump (own writes)

    /// Moves items to the front of the history and puts them back into the history, keeping the given
    /// order (first id ends up first). Used when Ablage's own pasteboard write is seen.
    /// Returns the ids that existed (deleted items stay deleted).
    @discardableResult
    public func bump(_ ids: [ItemID]) throws -> [ItemID] {
        let timestamp = now()
        var bumped: [ItemID] = []
        try db.transaction {
            for (offset, id) in ids.enumerated() {
                // The last id gets `now`, earlier ids a millisecond more each, so all stay ahead of older items.
                let copiedAt = timestamp.addingTimeInterval(Double(ids.count - 1 - offset) * 0.001)
                let changed = try db.run(
                    "UPDATE items SET last_copied_at = ?, in_history = 1 WHERE id = ? AND \(ItemRows.live)",
                    [.date(copiedAt), .text(id.uuidString)]
                )
                if changed > 0 { bumped.append(id) }
            }
        }
        if !bumped.isEmpty { notify(.bumped, bumped) }
        return bumped
    }

    // MARK: Update

    /// Sets the user title. `nil` or blank resets to the type name.
    public func setTitle(_ title: String?, for id: ItemID) throws {
        let value = title?.trimmed.nilIfEmpty
        let changed = try db.run(
            "UPDATE items SET title = ?, updated_at = ? WHERE id = ?",
            [.optional(value), .date(now()), .text(id.uuidString)]
        )
        guard changed > 0 else { throw ItemStoreError.itemNotFound(id) }
        notify(.updated, [id])
    }

    /// Stores OCR text. `nil` marks the item as not processed, `""` as processed without text.
    public func setOCRText(_ text: String?, for id: ItemID) throws {
        let changed = try db.run("UPDATE items SET ocr_text = ? WHERE id = ?", [.optional(text), .text(id.uuidString)])
        guard changed > 0 else { throw ItemStoreError.itemNotFound(id) }
        notify(.updated, [id])
    }

    /// Stores fetched link metadata and marks the fetch as done (also when everything is `nil`).
    public func setLinkMetadata(for id: ItemID, title: String?, iconData: Data?, imageData: Data?) throws {
        var leases: [BlobRef] = []
        defer { blobStore.release(leases) }
        let iconRef = try iconData.map { try blobStore.write($0, lease: true) }
        leases += [iconRef].compactMap { $0 }
        let imageRef = try imageData.map { try blobStore.write($0, lease: true) }
        leases += [imageRef].compactMap { $0 }
        let changed = try db.run(
            "UPDATE items SET link_title = COALESCE(?, link_title), link_icon_ref = COALESCE(?, link_icon_ref), link_image_ref = COALESCE(?, link_image_ref), link_fetched_at = ? WHERE id = ?",
            [.optional(title?.trimmed.nilIfEmpty), .optional(iconRef?.rawValue), .optional(imageRef?.rawValue),
             .date(now()), .text(id.uuidString)]
        )
        guard changed > 0 else { throw ItemStoreError.itemNotFound(id) }
        notify(.updated, [id])
    }

    /// Replaces the content of an item (edits). Re-classifies, recomputes checksum, text and thumbnail,
    /// rewrites all representations. Keeps id, title, timestamps (except `updatedAt`) and list membership.
    /// OCR is reset; link metadata is reset when the URL changes.
    @discardableResult
    public func replaceContent(of id: ItemID, with snapshot: PasteboardSnapshot) async throws -> ClipItem {
        guard item(id) != nil else { throw ItemStoreError.itemNotFound(id) }
        let prepared = try await preparer.prepare(snapshot)
        defer { blobStore.release(prepared.leases) }
        guard let old = item(id) else { throw ItemStoreError.itemNotFound(id) }
        let c = prepared.classification
        let urlChanged = old.url != c.url
        try db.transaction {
            try db.run("""
                UPDATE items SET
                    kind = ?, text = ?, is_rich_text = ?, url = ?, color = ?, file_urls = ?, file_names = ?,
                    image_width = ?, image_height = ?, thumbnail_ref = ?, char_count = ?, byte_size = ?,
                    checksum = ?, updated_at = ?, ocr_text = NULL
                WHERE id = ?
                """, [
                    .text(c.kind.rawValue), .text(c.text), .bool(c.isRichText), .optional(c.url?.absoluteString),
                    .optional(c.colorHex), .optional(ItemRows.encodeURLs(c.fileURLs)),
                    .optional(ItemRows.fileNames(c.fileURLs)),
                    .optional(prepared.imageSize?.width), .optional(prepared.imageSize?.height),
                    .optional(prepared.thumbnailRef?.rawValue), .int(c.charCount), .int(prepared.byteSize),
                    .text(c.checksum), .date(now()), .text(id.uuidString),
                ])
            if urlChanged {
                try db.run(
                    "UPDATE items SET link_title = ?, link_icon_ref = NULL, link_image_ref = NULL, link_fetched_at = NULL WHERE id = ?",
                    [.optional(c.linkTitle), .text(id.uuidString)]
                )
            } else if let linkTitle = c.linkTitle {
                try db.run("UPDATE items SET link_title = ? WHERE id = ?", [.text(linkTitle), .text(id.uuidString)])
            }
            try db.run("DELETE FROM representations WHERE item_id = ?", [.text(id.uuidString)])
            try insertRepresentations(prepared.representations, for: id)
        }
        notify(.updated, [id])
        guard let updated = item(id) else { throw ItemStoreError.itemNotFound(id) }
        return updated
    }
}
