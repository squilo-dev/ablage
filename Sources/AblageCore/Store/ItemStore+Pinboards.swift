import Foundation

extension ItemStore {
    // MARK: Pinboard CRUD

    public func pinboard(_ id: PinboardID) -> Pinboard? {
        pinboards.first { $0.id == id }
    }

    func reloadPinboards() {
        do {
            pinboards = try db.query(
                "SELECT id, name, color, sort_order, created_at, import_source_id FROM pinboards ORDER BY sort_order, created_at"
            ) { row in
                guard let id = row.string(0).flatMap(UUID.init(uuidString:)) else { return nil }
                return Pinboard(
                    id: id,
                    name: row.string(1) ?? "",
                    color: row.string(2).flatMap(PinboardColor.init(rawValue:)) ?? .gray,
                    sortOrder: row.int(3),
                    createdAt: row.date(4) ?? .distantPast,
                    importSourceID: row.string(5)
                )
            }.compactMap { $0 }
        } catch {
            logError(error, "reloadPinboards")
        }
    }

    /// Creates a pinboard at the end of the tab list. With an `importSourceID` that already exists,
    /// the existing pinboard is returned unchanged.
    @discardableResult
    public func createPinboard(name: String, color: PinboardColor, importSourceID: String? = nil) throws -> Pinboard {
        if let importSourceID, let existing = pinboards.first(where: { $0.importSourceID == importSourceID }) {
            return existing
        }
        let pinboard = Pinboard(
            name: name.trimmed,
            color: color,
            sortOrder: (pinboards.map(\.sortOrder).max() ?? -1) + 1,
            createdAt: now(),
            importSourceID: importSourceID
        )
        try db.run(
            "INSERT INTO pinboards (id, name, color, sort_order, created_at, import_source_id) VALUES (?, ?, ?, ?, ?, ?)",
            [.text(pinboard.id.uuidString), .text(pinboard.name), .text(color.rawValue), .int(pinboard.sortOrder),
             .date(pinboard.createdAt), .optional(importSourceID)]
        )
        reloadPinboards()
        notify(.pinboards)
        return pinboard
    }

    /// Renames and/or recolours a pinboard. `nil` keeps the current value.
    public func updatePinboard(_ id: PinboardID, name: String? = nil, color: PinboardColor? = nil) throws {
        guard let current = pinboard(id) else { throw ItemStoreError.pinboardNotFound(id) }
        try db.run(
            "UPDATE pinboards SET name = ?, color = ? WHERE id = ?",
            [.text(name?.trimmed ?? current.name), .text((color ?? current.color).rawValue), .text(id.uuidString)]
        )
        reloadPinboards()
        notify(.pinboards)
    }

    /// Deletes a pinboard (not undoable). Its items that are not in the history are deleted;
    /// items that are also in the history stay there, unpinned.
    public func deletePinboard(_ id: PinboardID) throws {
        guard pinboard(id) != nil else { throw ItemStoreError.pinboardNotFound(id) }
        let affected = itemIDs(in: .pinboard(id))
        try db.transaction {
            try db.run("DELETE FROM items WHERE pinboard_id = ? AND in_history = 0", [.text(id.uuidString)])
            try db.run(
                "UPDATE items SET pinboard_id = NULL, pinboard_order = NULL WHERE pinboard_id = ?",
                [.text(id.uuidString)]
            )
            try db.run("DELETE FROM pinboards WHERE id = ?", [.text(id.uuidString)])
        }
        reloadPinboards()
        notify(.pinboards)
        if !affected.isEmpty { notify(.removed, affected) }
    }

    /// Sets the tab order. Pinboards missing from `ids` keep their relative order after the given ones.
    public func reorderPinboards(_ ids: [PinboardID]) throws {
        let known = Set(pinboards.map(\.id))
        var seen = Set<PinboardID>()
        var ordered = ids.filter { known.contains($0) && seen.insert($0).inserted }
        ordered += pinboards.map(\.id).filter { !seen.contains($0) }
        try db.transaction {
            for (index, id) in ordered.enumerated() {
                try db.run("UPDATE pinboards SET sort_order = ? WHERE id = ?", [.int(index), .text(id.uuidString)])
            }
        }
        reloadPinboards()
        notify(.pinboards)
    }

    /// Moves one pinboard tab to `index` (0 = first).
    public func movePinboard(_ id: PinboardID, to index: Int) throws {
        var ids = pinboards.map(\.id)
        guard let from = ids.firstIndex(of: id) else { throw ItemStoreError.pinboardNotFound(id) }
        ids.remove(at: from)
        ids.insert(id, at: min(max(index, 0), ids.count))
        try reorderPinboards(ids)
    }

    // MARK: Pinning

    /// Pins items to a pinboard (Paste semantics): they stay in the history, an item pinned elsewhere moves,
    /// newly pinned items go to the front in the given order. Items already on this pinboard keep their place.
    /// Deleted items are skipped.
    public func pin(_ ids: [ItemID], to pinboardID: PinboardID) throws {
        guard pinboard(pinboardID) != nil else { throw ItemStoreError.pinboardNotFound(pinboardID) }
        let live = try memberships(of: ids).map(\.id)
        guard !live.isEmpty else { return }
        try db.transaction { try pinRows(live, to: pinboardID) }
        notify(.membership, live)
    }

    /// Unpins items ("Vom Pinboard lösen"). An item that is still in the history keeps its place there. An item
    /// that is no longer in the history returns to its front (first id first): with its old copy date it would land
    /// deep in the history and be deleted by the next retention pass.
    public func unpin(_ ids: [ItemID]) throws {
        var seen = Set<ItemID>()
        let unique = ids.filter { seen.insert($0).inserted }
        let timestamp = now()
        try db.transaction {
            for (offset, id) in unique.enumerated() {
                let copiedAt = timestamp.addingTimeInterval(Double(unique.count - 1 - offset) * 0.001)
                // SET expressions see the old row, so `in_history = 0` means "was not in the history".
                try db.run(
                    """
                    UPDATE items SET pinboard_id = NULL, pinboard_order = NULL, in_history = 1,
                        last_copied_at = CASE WHEN in_history = 0 THEN ? ELSE last_copied_at END
                    WHERE id = ? AND pinboard_id IS NOT NULL
                    """,
                    [.date(copiedAt), .text(id.uuidString)]
                )
            }
        }
        notify(.membership, unique)
    }

    /// Moves items inside a pinboard. `index` is the destination offset in the current order
    /// (same meaning as SwiftUI `onMove`'s `toOffset`). Moved items keep their relative order.
    public func moveItems(_ ids: [ItemID], in pinboardID: PinboardID, to index: Int) throws {
        let current = itemIDs(in: .pinboard(pinboardID))
        let moving = Set(ids)
        let clamped = min(max(index, 0), current.count)
        let before = current[..<clamped].filter { !moving.contains($0) }
        let after = current[clamped...].filter { !moving.contains($0) }
        let moved = current.filter { moving.contains($0) }
        try reorderItems(in: pinboardID, orderedIDs: before + moved + after)
    }

    /// Sets the full order of a pinboard. Items of the pinboard missing from `orderedIDs` follow at the end.
    public func reorderItems(in pinboardID: PinboardID, orderedIDs: [ItemID]) throws {
        let current = itemIDs(in: .pinboard(pinboardID))
        let members = Set(current)
        var seen = Set<ItemID>()
        var order = orderedIDs.filter { members.contains($0) && seen.insert($0).inserted }
        order += current.filter { !seen.contains($0) }
        try db.transaction {
            for (index, id) in order.enumerated() {
                try db.run("UPDATE items SET pinboard_order = ? WHERE id = ?", [.int(index), .text(id.uuidString)])
            }
        }
        notify(.membership, order)
    }

    /// Pins rows without notifying (callers run inside a transaction).
    func pinRows(_ ids: [ItemID], to pinboardID: PinboardID) throws {
        let pinned = try db.query(
            "SELECT id FROM items WHERE pinboard_id = ?", [.text(pinboardID.uuidString)]
        ) { $0.string(0).flatMap(UUID.init(uuidString:)) }
        let alreadyThere = Set(pinned.compactMap { $0 })
        var seen = Set<ItemID>()
        let newOnes = ids.filter { !alreadyThere.contains($0) && seen.insert($0).inserted }
        guard !newOnes.isEmpty else { return }
        let minOrder = try db.scalarInt(
            "SELECT MIN(pinboard_order) FROM items WHERE pinboard_id = ?", [.text(pinboardID.uuidString)]
        ).map(Int.init) ?? 0
        let start = minOrder - newOnes.count
        for (offset, id) in newOnes.enumerated() {
            try db.run(
                "UPDATE items SET pinboard_id = ?, pinboard_order = ? WHERE id = ?",
                [.text(pinboardID.uuidString), .int(start + offset), .text(id.uuidString)]
            )
        }
    }
}
