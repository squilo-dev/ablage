import Foundation

extension ItemStore {
    // MARK: Delete

    /// Deletes items as seen from a list (SPEC §3, Paste semantics):
    /// - `.history`: items leave the history; pinned items stay on their pinboard.
    /// - `.pinboard(id)`: items leave that pinboard; items that are also in the history stay there.
    /// - `nil` (search results): items leave every list.
    ///
    /// Only list membership changes, so even thousands of items take a few milliseconds. An item that ends up
    /// in no list is deleted: it disappears from every list and search at once, and the sweep removes the row
    /// and its files once no undo token refers to it (`undoLimit`, `undoLifetime`, `clearUndoHistory()`).
    ///
    /// Returns an undo token (also pushed onto the store's undo stack for `undoLastDeletion()`),
    /// or nil when nothing was affected.
    @discardableResult
    public func delete(_ ids: [ItemID], from list: ItemList?) throws -> DeletionUndo? {
        expireUndoTokens()
        var seen = Set<ItemID>()
        let unique = ids.filter { seen.insert($0).inserted }
        let affected = try memberships(of: unique).filter { membership in
            switch list {
            case .history: membership.inHistory
            case .pinboard(let id): membership.pinboardID == id
            case nil: true
            }
        }
        guard !affected.isEmpty else { return nil }
        let change = switch list {
        case .history: "in_history = 0"
        case .pinboard: "pinboard_id = NULL, pinboard_order = NULL"
        case nil: "in_history = 0, pinboard_id = NULL, pinboard_order = NULL"
        }
        try db.transaction {
            _ = try db.run(
                "UPDATE items SET \(change) WHERE id IN (SELECT value FROM json_each(?))",
                [.jsonArray(affected.map(\.id))]
            )
        }
        let token = DeletionUndo(memberships: affected, createdAt: now())
        undoStack.append(token)
        if undoStack.count > Self.undoLimit {
            undoStack.removeFirst(undoStack.count - Self.undoLimit)
            scheduleSweep()
        }
        canUndoDeletion = true
        notify(.removed, token.itemIDs)
        return token
    }

    // MARK: Undo

    /// Restores the list membership from before a deletion. Membership gained since then is kept
    /// (an item copied again stays at the front of the history, an item pinned elsewhere stays there).
    /// Items whose pinboard was deleted meanwhile return to the history. When the same content was copied
    /// again as a new item meanwhile, that item gets the old membership and title instead of a duplicate.
    /// Returns the restored ids (for a merged item, the id of the item it was merged into).
    @discardableResult
    public func undo(_ token: DeletionUndo) throws -> [ItemID] {
        let states = try rowStates(of: token.memberships.map(\.id))
        let current = Dictionary(states.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let twins = try copiedAgain(states.filter(\.isOrphan).map(\.checksum), since: token.createdAt)
        var restored: [ItemID] = []
        var direct: [ItemMembership] = []
        var merges: [(membership: ItemMembership, title: String?)] = []
        for saved in token.memberships {
            guard let state = current[saved.id] else { continue }   // swept meanwhile
            var target = saved
            if let pinboardID = saved.pinboardID, pinboard(pinboardID) == nil {
                target = ItemMembership(id: saved.id, inHistory: true, pinboardID: nil, pinboardOrder: nil)
            }
            if state.isOrphan, let twin = twins[state.checksum] {
                let onto = ItemMembership(
                    id: twin.id, inHistory: target.inHistory, pinboardID: target.pinboardID, pinboardOrder: target.pinboardOrder
                )
                merges.append((onto, state.title))
                restored.append(twin.id)
            } else {
                direct.append(target)
                restored.append(saved.id)
            }
        }
        try db.transaction {
            try restore(direct)
            for merge in merges { try restore(merge.membership, title: merge.title) }
        }
        undoStack.removeAll { $0.id == token.id }
        canUndoDeletion = !undoStack.isEmpty
        if !merges.isEmpty { scheduleSweep() }
        var seen = Set<ItemID>()
        restored = restored.filter { seen.insert($0).inserted }
        if !restored.isEmpty { notify(.restored, restored) }
        return restored
    }

    /// Undoes the most recent deletion (⌘Z). Returns the restored ids (empty if nothing to undo).
    @discardableResult
    public func undoLastDeletion() throws -> [ItemID] {
        expireUndoTokens()
        guard let token = undoStack.last else { return [] }
        return try undo(token)
    }

    /// Forgets all pending undo tokens. Their deleted items are removed for good (rows and files).
    public func clearUndoHistory() {
        undoStack.removeAll()
        canUndoDeletion = false
        scheduleSweep()
    }

    /// Drops undo tokens older than `undoLifetime`, so deleted items do not stay on disk for the whole session.
    func expireUndoTokens() {
        let oldest = now().addingTimeInterval(-Self.undoLifetime)
        let count = undoStack.count
        undoStack.removeAll { $0.createdAt < oldest }
        guard undoStack.count != count else { return }
        canUndoDeletion = !undoStack.isEmpty
        scheduleSweep()
    }

    /// Items that an undo token can still restore. The sweep keeps their rows.
    var undoProtectedIDs: Set<ItemID> {
        undoStack.reduce(into: Set()) { $0.formUnion($1.itemIDs) }
    }

    // MARK: Sweep

    /// Starts (or extends) the removal of rows that are in no list and not needed for undo.
    /// Runs on the main actor in small transactions with short pauses, so the UI never waits for it.
    func scheduleSweep() {
        sweepRequested = true
        guard sweepTask == nil else { return }
        sweepTask = Task { @MainActor [weak self] in
            while let store = self, store.sweepRequested {
                store.sweepRequested = false
                await store.sweepOrphans()
            }
            self?.sweepTask = nil
        }
    }

    /// Waits until scheduled sweeps are done (blob GC, tests).
    public func waitForSweep() async {
        while let task = sweepTask { await task.value }
    }

    private func sweepOrphans() async {
        var lastSeq: Int64 = 0
        var freedRefs = Set<BlobRef>()
        var deleted = 0
        while true {
            let batch: [(seq: Int64, id: ItemID?)]
            do {
                batch = try db.query(
                    """
                    SELECT seq, id FROM items INDEXED BY items_orphans
                    WHERE in_history = 0 AND pinboard_id IS NULL AND seq > ? ORDER BY seq LIMIT ?
                    """,
                    [.integer(lastSeq), .int(Self.sweepBatchSize)]
                ) { ($0.int64(0), $0.string(1).flatMap(UUID.init(uuidString:))) }
            } catch {
                logError(error, "sweep")
                break
            }
            guard let last = batch.last else { break }
            lastSeq = last.seq
            let protected = undoProtectedIDs
            let seqs = batch.filter { $0.id.map { !protected.contains($0) } ?? true }.map(\.seq)
            if !seqs.isEmpty {
                do {
                    freedRefs.formUnion(try blobRefs(ofRows: seqs))
                    deleted += try db.transaction {
                        try db.run(
                            // `+`: look rows up by seq, not through the membership index.
                            "DELETE FROM items WHERE seq IN (SELECT value FROM json_each(?)) AND +in_history = 0 AND +pinboard_id IS NULL",
                            [.jsonArray(seqs)]
                        )
                    }
                } catch {
                    logError(error, "sweep")
                    break
                }
            }
            guard batch.count == Self.sweepBatchSize else { break }
            await pause()
        }
        guard deleted > 0 else { return }
        await removeFreedBlobs(freedRefs)
        await compactIfNeeded()
    }

    /// Blob refs of rows (by `seq`): thumbnails, link images and representations.
    private func blobRefs(ofRows seqs: [Int64]) throws -> Set<BlobRef> {
        let rows = SQLValue.jsonArray(seqs)
        let sql = """
            SELECT thumbnail_ref FROM items WHERE seq IN (SELECT value FROM json_each(?1)) AND thumbnail_ref IS NOT NULL
            UNION SELECT link_icon_ref FROM items WHERE seq IN (SELECT value FROM json_each(?1)) AND link_icon_ref IS NOT NULL
            UNION SELECT link_image_ref FROM items WHERE seq IN (SELECT value FROM json_each(?1)) AND link_image_ref IS NOT NULL
            UNION SELECT blob_ref FROM representations
                WHERE item_id IN (SELECT id FROM items WHERE seq IN (SELECT value FROM json_each(?1))) AND blob_ref IS NOT NULL
            """
        return Set(try db.query(sql, [rows]) { $0.string(0) }.compactMap { $0.map(BlobRef.init(rawValue:)) })
    }

    /// Deletes the files of swept rows right away (no grace period) unless something still references them
    /// or a capture is writing them now (`BlobStore` lease). Checked and deleted in small batches on the
    /// main actor, so no insert can commit a reference between the check and the deletion.
    private func removeFreedBlobs(_ refs: Set<BlobRef>) async {
        let candidates = Array(refs)
        for (index, batch) in candidates.chunked(into: Self.blobRemovalBatchSize).enumerated() {
            if index > 0 { await pause() }
            let unreferenced = Set(batch).subtracting(referencedBlobRefs(among: Array(batch)))
            let removed = blobStore.removeUnlessLeased(unreferenced)
            sweptBlobs.removedFiles += removed.removedFiles
            sweptBlobs.removedBytes += removed.removedBytes
        }
    }

    /// A short pause between sweep steps so the main actor can handle events.
    private func pause() async {
        try? await Task.sleep(for: .milliseconds(2))
    }

    // MARK: Rows

    /// Current membership of live rows (in some list), in the order of `ids`.
    func memberships(of ids: [ItemID]) throws -> [ItemMembership] {
        guard !ids.isEmpty else { return [] }
        let rows = try db.query(
            "SELECT id, in_history, pinboard_id, pinboard_order FROM items WHERE id IN (SELECT value FROM json_each(?)) AND \(ItemRows.live)",
            [.jsonArray(ids)]
        ) { row -> ItemMembership? in
            guard let id = row.string(0).flatMap(UUID.init(uuidString:)) else { return nil }
            return ItemMembership(
                id: id, inHistory: row.bool(1), pinboardID: row.string(2).flatMap(UUID.init(uuidString:)),
                pinboardOrder: row.isNull(3) ? nil : row.int(3)
            )
        }
        let byID = Dictionary(rows.compactMap { $0 }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byID[$0] }
    }

    /// Membership, checksum and title of rows, including deleted rows that wait for the sweep.
    private func rowStates(of ids: [ItemID]) throws -> [RowState] {
        guard !ids.isEmpty else { return [] }
        return try db.query(
            "SELECT \(RowState.columns) FROM items WHERE id IN (SELECT value FROM json_each(?))", [.jsonArray(ids)],
            map: RowState.init(row:)
        ).compactMap { $0 }
    }

    /// Live items with one of these checksums that were copied (or created) after `date`, newest per checksum.
    private func copiedAgain(_ checksums: [String], since date: Date) throws -> [String: RowState] {
        guard !checksums.isEmpty else { return [:] }
        let rows = try db.query(
            """
            SELECT \(RowState.columns) FROM items
            WHERE checksum IN (SELECT value FROM json_each(?)) AND last_copied_at >= ? AND \(ItemRows.live)
            ORDER BY last_copied_at DESC
            """,
            [.jsonArray(Array(Set(checksums))), .date(date)], map: RowState.init(row:)
        )
        return Dictionary(rows.compactMap { $0 }.map { ($0.checksum, $0) }, uniquingKeysWith: { newest, _ in newest })
    }

    /// Puts saved memberships back in one statement (ids must be unique). Membership a row has gained since
    /// the deletion is kept: it stays in the history if it is there, and keeps a pinboard it has.
    private func restore(_ memberships: [ItemMembership]) throws {
        guard !memberships.isEmpty else { return }
        let rows: [[String: Any]] = memberships.map { membership in
            [
                "id": membership.id.uuidString, "h": membership.inHistory ? 1 : 0,
                "p": membership.pinboardID?.uuidString ?? NSNull(), "o": membership.pinboardOrder ?? NSNull(),
            ]
        }
        let json = String(decoding: try JSONSerialization.data(withJSONObject: rows), as: UTF8.self)
        // SET expressions see the row before the update, so the order of the assignments does not matter.
        try db.run(
            """
            UPDATE items SET
                in_history = MAX(items.in_history, s.h),
                pinboard_order = CASE WHEN items.pinboard_id IS NULL THEN s.o ELSE items.pinboard_order END,
                pinboard_id = COALESCE(items.pinboard_id, s.p)
            FROM (
                SELECT json_extract(value, '$.id') AS id, json_extract(value, '$.h') AS h,
                       json_extract(value, '$.p') AS p, json_extract(value, '$.o') AS o
                FROM json_each(?)
            ) AS s
            WHERE items.id = s.id
            """,
            [.text(json)]
        )
    }

    /// Puts a saved membership and title onto the row with `membership.id` (undo merged into a new copy),
    /// keeping membership and title the row already has.
    private func restore(_ membership: ItemMembership, title: String?) throws {
        try db.run(
            """
            UPDATE items SET
                in_history = MAX(in_history, ?),
                pinboard_order = CASE WHEN pinboard_id IS NULL THEN ? ELSE pinboard_order END,
                pinboard_id = COALESCE(pinboard_id, ?),
                title = COALESCE(title, ?)
            WHERE id = ?
            """,
            [
                .bool(membership.inHistory), .optional(membership.pinboardOrder),
                .optional(membership.pinboardID?.uuidString), .optional(title), .text(membership.id.uuidString),
            ]
        )
    }
}

/// Membership, checksum and title of one row (undo).
private struct RowState {
    static let columns = "id, in_history, pinboard_id, pinboard_order, checksum, title"

    let id: ItemID
    let inHistory: Bool
    let pinboardID: PinboardID?
    let pinboardOrder: Int?
    let checksum: String
    let title: String?

    var isOrphan: Bool { !inHistory && pinboardID == nil }

    init?(row: Row) {
        guard let id = row.string(0).flatMap(UUID.init(uuidString:)) else { return nil }
        self.id = id
        inHistory = row.bool(1)
        pinboardID = row.string(2).flatMap(UUID.init(uuidString:))
        pinboardOrder = row.isNull(3) ? nil : row.int(3)
        checksum = row.string(4) ?? ""
        title = row.string(5)
    }
}
