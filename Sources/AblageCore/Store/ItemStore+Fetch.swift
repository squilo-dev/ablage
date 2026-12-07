import Foundation

extension ItemStore {
    /// SQL condition and ORDER BY for a list.
    /// History: newest copy first. Pinboard: user order (ascending `pinboard_order`), newest first as tie-break.
    func listClause(_ list: ItemList) -> (condition: String, order: String, bindings: [SQLValue]) {
        switch list {
        case .history:
            return ("in_history = 1", "last_copied_at DESC, seq DESC", [])
        case .pinboard(let id):
            return ("pinboard_id = ?", "pinboard_order ASC, last_copied_at DESC, seq DESC", [.text(id.uuidString)])
        }
    }

    /// One page of a list. History is newest first, pinboards in their user order.
    public func items(in list: ItemList, offset: Int = 0, limit: Int = 100) -> [ClipItem] {
        observeReads()
        let clause = listClause(list)
        do {
            return try db.query(
                "SELECT \(ItemRows.select) FROM items WHERE \(clause.condition) ORDER BY \(clause.order) LIMIT ? OFFSET ?",
                clause.bindings + [.int(limit), .int(offset)], map: ItemRows.item(from:)
            ).compactMap { $0 }
        } catch {
            logError(error, "items(in:)")
            return []
        }
    }

    /// Number of items in a list.
    public func count(in list: ItemList) -> Int {
        observeReads()
        let clause = listClause(list)
        return Int((try? db.scalarInt("SELECT COUNT(*) FROM items WHERE \(clause.condition)", clause.bindings)) ?? 0)
    }

    /// All ids of a list in display order (select all, keyboard navigation).
    public func itemIDs(in list: ItemList) -> [ItemID] {
        observeReads()
        let clause = listClause(list)
        do {
            return try db.query(
                "SELECT id FROM items WHERE \(clause.condition) ORDER BY \(clause.order)",
                clause.bindings
            ) { $0.string(0).flatMap(UUID.init(uuidString:)) }.compactMap { $0 }
        } catch {
            logError(error, "itemIDs(in:)")
            return []
        }
    }

    /// Display position of an item inside a list, or nil if it is not in that list (⌘G, scroll-to).
    public func position(of id: ItemID, in list: ItemList) -> Int? {
        itemIDs(in: list).firstIndex(of: id)
    }

    /// The item with this id, or nil when it does not exist or was deleted.
    public func item(_ id: ItemID) -> ClipItem? {
        observeReads()
        do {
            return try db.queryFirst(
                "SELECT \(ItemRows.select) FROM items WHERE id = ? AND \(ItemRows.live)", [.text(id.uuidString)],
                map: ItemRows.item(from:)
            ) ?? nil
        } catch {
            logError(error, "item(_:)")
            return nil
        }
    }

    /// Items for the given ids, in the order of `ids`. Missing and deleted ids are skipped.
    /// One SQL statement for any number of ids (a JSON array), so the statement cache does not grow.
    public func items(_ ids: [ItemID]) -> [ClipItem] {
        observeReads()
        guard !ids.isEmpty else { return [] }
        var byID: [ItemID: ClipItem] = [:]
        do {
            let rows = try db.query(
                "SELECT \(ItemRows.select) FROM items WHERE id IN (SELECT value FROM json_each(?)) AND \(ItemRows.live)",
                [.jsonArray(ids)], map: ItemRows.item(from:)
            )
            for case let item? in rows { byID[item.id] = item }
        } catch {
            logError(error, "items(_:)")
        }
        return ids.compactMap { byID[$0] }
    }

    /// The item imported from this Paste id. Also finds a deleted item while it can still be undone,
    /// so a re-import does not collide with it.
    public func item(importSourceID: String) -> ClipItem? {
        observeReads()
        return (try? db.queryFirst(
            "SELECT \(ItemRows.select) FROM items WHERE import_source_id = ?", [.text(importSourceID)],
            map: ItemRows.item(from:)
        )) ?? nil
    }

    // MARK: Content

    /// Stored representations of an item (metadata and inline payloads; blob payloads via `data(for:)`).
    public func representations(of id: ItemID) -> [StoredRepresentation] {
        do {
            return try db.query(
                "SELECT item_index, position, type, size, data, blob_ref FROM representations WHERE item_id = ? ORDER BY item_index, position",
                [.text(id.uuidString)]
            ) { row in
                let storage: PayloadStorage = row.string(5).map { .blob(BlobRef(rawValue: $0)) } ?? .inline(row.data(4) ?? Data())
                return StoredRepresentation(
                    itemIndex: row.int(0), position: row.int(1), type: row.string(2) ?? "", size: row.int(3), storage: storage
                )
            }
        } catch {
            logError(error, "representations(of:)")
            return []
        }
    }

    public func data(for representation: StoredRepresentation) -> Data? {
        blobStore.data(for: representation.storage)
    }

    /// The full pasteboard content of an item, ready to write back. Representations whose blob file is
    /// missing are left out.
    public func snapshot(of id: ItemID) -> PasteboardSnapshot? {
        let reps = representations(of: id)
        guard !reps.isEmpty else { return nil }
        var items: [PasteboardSnapshot.Item] = []
        var currentIndex: Int?
        for rep in reps {
            guard let data = data(for: rep) else { continue }
            if rep.itemIndex != currentIndex {
                items.append(PasteboardSnapshot.Item(representations: []))
                currentIndex = rep.itemIndex
            }
            items[items.count - 1].representations.append(.init(type: rep.type, data: data))
        }
        return PasteboardSnapshot(items: items)
    }

    /// Full plain text of an item (not capped like `ClipItem.text`): text content, URL, hex, or file paths.
    /// Images return their OCR text or "".
    public func plainText(of item: ClipItem) -> String {
        switch item.kind {
        case .link:
            // The text as copied: `URL.absoluteString` would percent-encode umlauts and spaces.
            return item.text.isEmpty ? (item.url?.absoluteString ?? "") : item.text
        case .color:
            return item.text.isEmpty ? (item.colorHex ?? "") : item.text
        case .file:
            return item.fileURLs.map { $0.isFileURL ? $0.path : $0.absoluteString }.joined(separator: "\n")
        case .image:
            return item.ocrText ?? ""
        case .text:
            if item.charCount <= item.text.count { return item.text }
            guard let snapshot = snapshot(of: item.id) else { return item.text }
            return ContentClassifier.plainText(in: snapshot) ?? ContentClassifier.richPlainText(in: snapshot) ?? item.text
        }
    }

    /// Thumbnail PNG (images).
    public func thumbnailData(of item: ClipItem) -> Data? {
        item.thumbnailRef.flatMap { blobStore.data(for: $0) }
    }

    /// The best full-size image representation (PNG, TIFF, JPEG, HEIC, … or PDF) of an item.
    public func primaryImage(of id: ItemID) -> (type: String, data: Data)? {
        let reps = representations(of: id)
        let types = reps.map(\.type)
        let type = PasteboardTypes.preferredImageTypes.first(where: types.contains)
            ?? types.first(where: PasteboardTypes.isImageType)
        guard let type, let rep = reps.first(where: { $0.type == type }), let data = data(for: rep) else { return nil }
        return (type, data)
    }

    // MARK: Work queues for background services

    /// Image items whose OCR has not run yet (`ocr_text IS NULL`), newest first.
    public func itemsNeedingOCR(limit: Int = 20) -> [ClipItem] {
        (try? db.query(
            "SELECT \(ItemRows.select) FROM items WHERE kind = 'image' AND ocr_text IS NULL AND \(ItemRows.live) ORDER BY last_copied_at DESC LIMIT ?",
            [.int(limit)], map: ItemRows.item(from:)
        ).compactMap { $0 }) ?? []
    }

    /// Link items without fetched metadata (`link_fetched_at IS NULL`), newest first.
    public func itemsNeedingLinkMetadata(limit: Int = 20) -> [ClipItem] {
        (try? db.query(
            "SELECT \(ItemRows.select) FROM items WHERE kind = 'link' AND link_fetched_at IS NULL AND \(ItemRows.live) ORDER BY last_copied_at DESC LIMIT ?",
            [.int(limit)], map: ItemRows.item(from:)
        ).compactMap { $0 }) ?? []
    }
}

extension Array {
    func chunked(into size: Int) -> [ArraySlice<Element>] {
        stride(from: 0, to: count, by: size).map { self[$0..<Swift.min($0 + size, count)] }
    }
}
