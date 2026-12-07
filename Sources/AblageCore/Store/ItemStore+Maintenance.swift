import Foundation

public struct PurgeResult: Hashable, Sendable {
    /// Unpinned items that were deleted.
    public var deleted: Int
    /// Pinned items that only left the history.
    public var removedFromHistory: Int

    public var total: Int { deleted + removedFromHistory }
}

public struct StoreStats: Hashable, Sendable {
    public var itemCount: Int
    public var historyCount: Int
    public var pinnedCount: Int
    public var pinboardCount: Int
    /// Sum of all representation sizes.
    public var contentBytes: Int
    /// SQLite database including WAL and SHM files.
    public var databaseBytes: Int
    /// Blob files on disk.
    public var blobBytes: Int

    public var totalBytes: Int { databaseBytes + blobBytes }
}

extension ItemStore {
    // MARK: Retention

    /// Number of history items last copied before `cutoff` (for the "reduce history limit" confirmation).
    public func historyCount(olderThan cutoff: Date) -> Int {
        observeReads()
        return Int((try? db.scalarInt(
            "SELECT COUNT(*) FROM items WHERE in_history = 1 AND last_copied_at < ?", [.date(cutoff)]
        )) ?? 0)
    }

    /// Retention: deletes unpinned history items last copied before `cutoff`; pinned ones only leave the history.
    /// The items leave the history at once; the rows are removed by the sweep in small steps
    /// (`collectGarbage()` waits for it).
    @discardableResult
    public func purgeHistory(olderThan cutoff: Date) throws -> PurgeResult {
        try purge(condition: "AND last_copied_at < ?", bindings: [.date(cutoff)])
    }

    /// "Verlauf löschen": empties the history. Pinned items and pinboards stay. Not undoable: earlier deletions
    /// can no longer be undone either, so nothing that was deleted comes back.
    @discardableResult
    public func eraseHistory() throws -> PurgeResult {
        let result = try purge(condition: "", bindings: [])
        clearUndoHistory()
        return result
    }

    private func purge(condition: String, bindings: [SQLValue]) throws -> PurgeResult {
        let result = try db.transaction {
            // Only the membership flag changes here (fast, no full-text index work); unpinned rows end up in
            // no list and are deleted by the sweep.
            let deleted = try db.run(
                "UPDATE items SET in_history = 0 WHERE in_history = 1 AND pinboard_id IS NULL \(condition)", bindings
            )
            let unlisted = try db.run(
                "UPDATE items SET in_history = 0 WHERE in_history = 1 AND pinboard_id IS NOT NULL \(condition)", bindings
            )
            return PurgeResult(deleted: deleted, removedFromHistory: unlisted)
        }
        if result.deleted > 0 { scheduleSweep() }
        if result.total > 0 { notify(.bulk) }
        return result
    }

    // MARK: Database file

    /// After large deletions: returns free pages to the file system in small steps (incremental vacuum),
    /// then truncates the WAL. Does nothing while less than `compactMinimumFreePages` and 10 % are free.
    func compactIfNeeded() async {
        guard (try? db.scalarInt("PRAGMA auto_vacuum")) == 2,
              let pages = try? db.scalarInt("PRAGMA page_count"),
              var free = try? db.scalarInt("PRAGMA freelist_count"),
              free >= Self.compactMinimumFreePages, free * 10 >= pages else { return }
        while free > 0 {
            do {
                try db.execute("PRAGMA incremental_vacuum(\(Self.vacuumStepPages))")
            } catch {
                logError(error, "incremental_vacuum")
                return
            }
            let left = (try? db.scalarInt("PRAGMA freelist_count")) ?? 0
            guard left < free else { break }
            free = left
            if free > 0 { try? await Task.sleep(for: .milliseconds(2)) }
        }
        do {
            try db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        } catch {
            logError(error, "wal_checkpoint")
        }
    }

    // MARK: Stats

    /// Counts and sizes. Blob sizes are computed off the main actor.
    public func stats() async -> StoreStats {
        func count(_ sql: String) -> Int { Int((try? db.scalarInt(sql)) ?? 0) }
        var stats = StoreStats(
            itemCount: count("SELECT COUNT(*) FROM items WHERE \(ItemRows.live)"),
            historyCount: count("SELECT COUNT(*) FROM items WHERE in_history = 1"),
            pinnedCount: count("SELECT COUNT(*) FROM items WHERE pinboard_id IS NOT NULL"),
            pinboardCount: count("SELECT COUNT(*) FROM pinboards"),
            contentBytes: count("SELECT COALESCE(SUM(byte_size), 0) FROM items WHERE \(ItemRows.live)"),
            databaseBytes: 0,
            blobBytes: 0
        )
        let fm = FileManager.default
        for suffix in ["", "-wal", "-shm"] {
            let path = location.databaseURL.path + suffix
            stats.databaseBytes += (try? fm.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
        }
        let blobStore = self.blobStore
        stats.blobBytes = await Task.detached(priority: .utility) { blobStore.totalSize() }.value
        return stats
    }

    // MARK: Blob garbage collection

    /// All blob refs referenced by the database (including deleted rows that undo can still restore).
    /// Reads only indexes.
    public func referencedBlobRefs() -> Set<BlobRef> {
        let sql = """
            SELECT blob_ref FROM representations WHERE blob_ref IS NOT NULL
            UNION SELECT thumbnail_ref FROM items WHERE thumbnail_ref IS NOT NULL
            UNION SELECT link_icon_ref FROM items WHERE link_icon_ref IS NOT NULL
            UNION SELECT link_image_ref FROM items WHERE link_image_ref IS NOT NULL
            """
        let refs = (try? db.query(sql) { $0.string(0) }) ?? []
        return Set(refs.compactMap { $0.map(BlobRef.init(rawValue:)) })
    }

    /// Which of `refs` the database references.
    func referencedBlobRefs(among refs: [BlobRef]) -> Set<BlobRef> {
        guard !refs.isEmpty else { return [] }
        let sql = """
            SELECT blob_ref FROM representations WHERE blob_ref IN (SELECT value FROM json_each(?1)) AND blob_ref IS NOT NULL
            UNION SELECT thumbnail_ref FROM items
                WHERE thumbnail_ref IN (SELECT value FROM json_each(?1)) AND thumbnail_ref IS NOT NULL
            UNION SELECT link_icon_ref FROM items
                WHERE link_icon_ref IN (SELECT value FROM json_each(?1)) AND link_icon_ref IS NOT NULL
            UNION SELECT link_image_ref FROM items
                WHERE link_image_ref IN (SELECT value FROM json_each(?1)) AND link_image_ref IS NOT NULL
            """
        do {
            let found = try db.query(sql, [.jsonArray(refs.map(\.rawValue))]) { $0.string(0) }
            return Set(found.compactMap { $0.map(BlobRef.init(rawValue:)) })
        } catch {
            logError(error, "referencedBlobRefs(among:)")
            return Set(refs)   // keep everything when unsure
        }
    }

    /// Removes deleted items whose undo time is over (sweep), then deletes blob files that nothing references.
    /// Files younger than `gracePeriod` seconds are kept because another process (or a capture that has not
    /// registered yet) may be about to reference them; files a capture of this process is writing are always kept.
    @discardableResult
    public func collectGarbage(gracePeriod: TimeInterval = 600) async -> BlobStore.CollectionResult {
        let sweptBefore = sweptBlobs
        expireUndoTokens()
        scheduleSweep()   // also rows left in no list by an earlier run (crash, quit during a sweep)
        await waitForSweep()
        let referenced = referencedBlobRefs()
        let blobStore = self.blobStore
        var result = await Task.detached(priority: .utility) {
            blobStore.collectGarbage(referenced: referenced, gracePeriod: gracePeriod)
        }.value
        result.removedFiles += sweptBlobs.removedFiles - sweptBefore.removedFiles
        result.removedBytes += sweptBlobs.removedBytes - sweptBefore.removedBytes
        return result
    }

    // MARK: Apps

    /// Cached app info for a bundle id.
    public func app(_ bundleID: String) -> AppInfo? {
        if let cached = appCache[bundleID] { return cached }
        let info = (try? db.queryFirst(
            "SELECT bundle_id, name, icon_png, header_color, updated_at FROM apps WHERE bundle_id = ?",
            [.text(bundleID)], map: Self.appInfo(from:)
        )) ?? nil
        if let info { appCache[bundleID] = info }
        return info
    }

    /// All known apps, sorted by name.
    public func apps() -> [AppInfo] {
        observeReads()
        return (try? db.query(
            "SELECT bundle_id, name, icon_png, header_color, updated_at FROM apps ORDER BY name COLLATE NOCASE",
            map: Self.appInfo(from:)
        )) ?? []
    }

    /// Bundle ids and names of apps that have at least one item (for filters), sorted by name.
    public func sourceApps() -> [SourceApp] {
        observeReads()
        return (try? db.query(
            "SELECT app_bundle_id, MAX(app_name) FROM items WHERE app_bundle_id IS NOT NULL AND \(ItemRows.live) GROUP BY app_bundle_id ORDER BY MAX(app_name) COLLATE NOCASE"
        ) { row in SourceApp(bundleID: row.string(0) ?? "", name: row.string(1) ?? row.string(0) ?? "") }) ?? []
    }

    public func upsertApp(_ app: AppInfo) throws {
        try db.run("""
            INSERT INTO apps (bundle_id, name, icon_png, header_color, updated_at) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(bundle_id) DO UPDATE SET
                name = excluded.name, icon_png = excluded.icon_png,
                header_color = excluded.header_color, updated_at = excluded.updated_at
            """, [
                .text(app.bundleID), .text(app.name), app.iconPNG.map(SQLValue.blob) ?? .null,
                .optional(app.headerColorHex), .date(app.updatedAt),
            ])
        appCache[app.bundleID] = app
        notify(.apps)
    }

    private static func appInfo(from row: Row) -> AppInfo {
        AppInfo(
            bundleID: row.string(0) ?? "",
            name: row.string(1) ?? "",
            iconPNG: row.data(2),
            headerColorHex: row.string(3),
            updatedAt: row.date(4) ?? .distantPast
        )
    }
}
