import AppKit
import SQLite3
import Testing
@testable import AblageCore

/// Regression tests for the store: transactions, NUL in text, statement cache, deletions, undo, files.
@Suite("Datenkern: Robustheit")
@MainActor
struct StoreRobustnessTests {
    // MARK: Transactions

    @Test func failedCommitLeavesTheConnectionUsable() async throws {
        let (store, _dir) = try makeStore()
        // A deferred foreign key is checked only at COMMIT, so COMMIT itself fails.
        #expect(throws: DatabaseError.self) {
            try store.db.transaction {
                try store.db.execute("PRAGMA defer_foreign_keys = ON")
                try store.db.run(
                    "INSERT INTO items (id, kind, checksum, created_at, last_copied_at, updated_at, pinboard_id) VALUES (?, 'text', 'x', 0, 0, 0, 'NOPE')",
                    [.text(UUID().uuidString)]
                )
            }
        }
        #expect(!store.db.isInTransaction, "the failed transaction was rolled back")
        let item = try await store.insert(textSnapshot("nach dem Fehler")).item
        #expect(store.items(in: .history).map(\.id) == [item.id])
        // Nested transactions (savepoints) work again too.
        try store.db.transaction { try store.db.transaction { _ = try store.db.run("UPDATE items SET title = 'T'") } }
        #expect(store.item(item.id)?.title == "T")
        #expect(try store.eraseHistory().deleted == 1)
        _ = _dir
    }

    // MARK: NUL in text

    @Test func textAfterNULIsStoredAndSearchable() async throws {
        let (store, _dir) = try makeStore()
        let item = try await store.insert(textSnapshot("Anfang\u{0}Ende sichtbar")).item
        #expect(item.text == "Anfang\u{0}Ende sichtbar")
        #expect(SearchEngine(store: store).run(SearchQuery(text: "sichtbar")).ids == [item.id])
        #expect(store.plainText(of: item) == "Anfang\u{0}Ende sichtbar")
        _ = _dir
    }

    @Test func emptyTextStaysEmptyNotNull() async throws {
        let (store, _dir) = try makeStore()
        try store.db.run("CREATE TEMP TABLE t (v TEXT)")
        try store.db.run("INSERT INTO t VALUES (?)", [.text("")])
        #expect(try store.db.scalarInt("SELECT COUNT(*) FROM t WHERE v = ''") == 1)
        #expect(try store.db.queryFirst("SELECT v FROM t") { $0.string(0) } == "")
        _ = _dir
    }

    // MARK: Statement cache

    @Test func statementCacheStaysBounded() async throws {
        let (store, _dir) = try makeStore()
        var ids: [ItemID] = []
        for index in 0..<120 {
            ids.append(try await store.insert(textSnapshot("Eintrag \(index)")).item.id)
        }
        for count in 1...ids.count {
            #expect(store.items(Array(ids.prefix(count))).count == count)
        }
        #expect(store.db.cachedStatementCount <= Database.statementCacheLimit)
        // Distinct SQL beyond the limit still works and keeps the cache bounded.
        for index in 0..<(Database.statementCacheLimit * 2) {
            #expect(try store.db.scalarInt("SELECT \(index) + COUNT(*) FROM items") == Int64(index + ids.count))
        }
        #expect(store.db.cachedStatementCount <= Database.statementCacheLimit)
        _ = _dir
    }

    @Test func nestedQueryKeepsItsStatementWhileEvicting() async throws {
        let (store, _dir) = try makeStore()
        for index in 0..<3 { _ = try await store.insert(textSnapshot("Zeile \(index)")) }
        // A query whose row mapping prepares many other statements: the outer one must survive eviction.
        let texts = try store.db.query("SELECT text FROM items ORDER BY seq") { row -> String in
            for index in 0..<(Database.statementCacheLimit + 5) {
                _ = try store.db.scalarInt("SELECT \(index) + 1")
            }
            return row.string(0) ?? ""
        }
        #expect(texts == ["Zeile 0", "Zeile 1", "Zeile 2"])
        _ = _dir
    }

    // MARK: Index-only reads

    @Test func historyIDsAndBlobRefsReadOnlyIndexes() async throws {
        let (store, _dir) = try makeStore()
        func plan(_ sql: String) throws -> String {
            try store.db.query("EXPLAIN QUERY PLAN " + sql) { $0.string(3) ?? "" }.joined(separator: " | ")
        }
        let ids = try plan("SELECT id FROM items WHERE in_history = 1 ORDER BY last_copied_at DESC, seq DESC")
        #expect(ids.contains("COVERING INDEX items_history"), "\(ids)")
        let refs = try plan("""
            SELECT blob_ref FROM representations WHERE blob_ref IS NOT NULL
            UNION SELECT thumbnail_ref FROM items WHERE thumbnail_ref IS NOT NULL
            UNION SELECT link_icon_ref FROM items WHERE link_icon_ref IS NOT NULL
            UNION SELECT link_image_ref FROM items WHERE link_image_ref IS NOT NULL
            """)
        #expect(!refs.contains("SCAN items"), "\(refs)")
        #expect(store.schemaVersion == 2)
        _ = _dir
    }

    // MARK: Unpin

    @Test func unpinningAnOldPinnedOnlyItemBringsItToTheFrontAndRetentionKeepsIt() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "Arbeit", color: .blue)
        let old = Date().addingTimeInterval(-90 * 86_400)
        let item = try await store.insert(
            textSnapshot("alt angeheftet"), options: InsertOptions(createdAt: old, inHistory: false, pinboardID: board.id)
        ).item
        let newer = try await store.insert(textSnapshot("neuer")).item

        try store.unpin([item.id])
        #expect(store.items(in: .history).map(\.id) == [item.id, newer.id], "back at the front of the history")
        let cutoff = try #require(RetentionPeriod.month.cutoff(from: Date()))
        try store.purgeHistory(olderThan: cutoff)
        await store.collectGarbage()
        #expect(store.item(item.id)?.inHistory == true, "retention must not delete what the user unpinned")
        _ = _dir
    }

    @Test func unpinningAnItemThatIsStillInTheHistoryKeepsItsPlace() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "Arbeit", color: .blue)
        let a = try await store.insert(textSnapshot("a"), options: InsertOptions(createdAt: Date().addingTimeInterval(-60))).item
        let b = try await store.insert(textSnapshot("b")).item
        try store.pin([a.id], to: board.id)
        try store.unpin([a.id])
        #expect(store.items(in: .history).map(\.id) == [b.id, a.id])
        #expect(store.item(a.id)?.lastCopiedAt == a.lastCopiedAt)
        _ = _dir
    }

    @Test func unpinOrderAndDeletedItems() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "P", color: .green)
        let x = try await store.insert(textSnapshot("x"), options: InsertOptions(inHistory: false, pinboardID: board.id)).item
        let y = try await store.insert(textSnapshot("y"), options: InsertOptions(inHistory: false, pinboardID: board.id)).item
        let gone = try await store.insert(textSnapshot("weg")).item
        try store.delete([gone.id], from: .history)
        try store.unpin([x.id, y.id, gone.id])
        #expect(store.items(in: .history).map(\.id) == [x.id, y.id], "first id first; a deleted item stays deleted")
        _ = _dir
    }

    // MARK: Delete per list

    @Test func deleteInAPinboardOnlyRemovesFromThatPinboard() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "Arbeit", color: .blue)
        let both = try await store.insert(textSnapshot("beides"), options: InsertOptions(pinboardID: board.id)).item
        let pinnedOnly = try await store.insert(textSnapshot("nur Pinboard"), options: InsertOptions(inHistory: false, pinboardID: board.id)).item

        let token = try #require(try store.delete([both.id, pinnedOnly.id], from: .pinboard(board.id)))
        #expect(store.count(in: .pinboard(board.id)) == 0)
        #expect(store.items(in: .history).map(\.id) == [both.id], "an item that is also in Verlauf stays there")
        #expect(store.item(pinnedOnly.id) == nil, "an item only on the pinboard is deleted")
        #expect(token.itemIDs == [both.id, pinnedOnly.id])

        try store.undoLastDeletion()
        #expect(Set(store.itemIDs(in: .pinboard(board.id))) == [both.id, pinnedOnly.id])
        #expect(store.item(pinnedOnly.id)?.inHistory == false)
        #expect(store.item(both.id)?.inHistory == true)
        _ = _dir
    }

    @Test func deleteFromSearchResultsRemovesFromEveryList() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "Arbeit", color: .blue)
        let item = try await store.insert(textSnapshot("überall"), options: InsertOptions(pinboardID: board.id)).item
        try store.delete([item.id], from: nil)
        #expect(store.item(item.id) == nil)
        #expect(store.count(in: .history) == 0 && store.count(in: .pinboard(board.id)) == 0)
        #expect(SearchEngine(store: store).run(SearchQuery(text: "überall")).ids.isEmpty)
        try store.undoLastDeletion()
        #expect(store.item(item.id)?.inHistory == true)
        #expect(store.item(item.id)?.pinboardID == board.id)
        _ = _dir
    }

    // MARK: Erase and undo

    @Test func undoAfterEraseHistoryRestoresNothing() async throws {
        let (store, _dir) = try makeStore()
        let secret = try await store.insert(textSnapshot("geheimes Passwort 123")).item
        _ = try await store.insert(textSnapshot("anderer Eintrag"))
        try store.delete([secret.id], from: .history)
        try store.eraseHistory()
        #expect(!store.canUndoDeletion)
        #expect(try store.undoLastDeletion().isEmpty)
        #expect(store.count(in: .history) == 0)
        await store.collectGarbage()
        #expect(try store.db.scalarInt("SELECT COUNT(*) FROM items") == 0, "the rows are gone, not only hidden")
        _ = _dir
    }

    // MARK: Erase removes files

    @Test func eraseHistoryRemovesTheFilesOfErasedItemsRightAway() async throws {
        let (store, _dir) = try makeStore()
        let png = makePNG(width: 300, height: 300, red: 0.3, green: 0.6, blue: 0.9)
        var noisy = png
        noisy.append(Data((0..<40_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }))
        let image = try await store.insert(snapshot([(PasteboardTypes.tiff, noisy), (PasteboardTypes.png, png)])).item
        let board = try store.createPinboard(name: "Bleibt", color: .red)
        let kept = try await store.insert(
            snapshot([("com.example.big", Data((0..<30_000).map { UInt8($0 % 211) }))]), options: InsertOptions(pinboardID: board.id)
        ).item
        let keptRefs = Set(store.representations(of: kept.id).compactMap(\.blobRef))
        #expect(image.thumbnailRef != nil)
        #expect(store.blobStore.allFiles().count >= 3)

        try store.eraseHistory()
        await store.collectGarbage()   // default grace period, as in Einstellungen
        #expect(Set(store.blobStore.allFiles().map(\.ref)) == keptRefs, "only the pinned item's file is left")
        #expect(store.snapshot(of: kept.id)?.firstData(for: "com.example.big") != nil)
        _ = _dir
    }

    // MARK: Undo after re-copy

    @Test func undoAfterCopyingTheSameContentAgainKeepsOneItem() async throws {
        let (store, _dir) = try makeStore()
        let first = try await store.insert(textSnapshot("Rechnung 42")).item
        try store.delete([first.id], from: .history)
        _ = try await store.insert(textSnapshot("Rechnung 42"))
        try store.undoLastDeletion()
        #expect(store.items(in: .history).map(\.text) == ["Rechnung 42"])
        _ = _dir
    }

    @Test func undoMergesIntoANewCopyOfTheSameContent() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "Arbeit", color: .blue)
        let first = try await store.insert(textSnapshot("Rechnung 42"), options: InsertOptions(title: "Meine Rechnung")).item
        try store.pin([first.id], to: board.id)
        try store.delete([first.id], from: nil)
        // A new item with the same content (for example a new text item) instead of a de-duplicated one.
        let again = try await store.insert(textSnapshot("Rechnung 42"), options: InsertOptions(deduplicate: false)).item
        let restored = try store.undoLastDeletion()
        #expect(restored == [again.id])
        #expect(store.items(in: .history).map(\.id) == [again.id])
        #expect(store.item(again.id)?.pinboardID == board.id)
        #expect(store.item(again.id)?.title == "Meine Rechnung")
        _ = _dir
    }

    @Test func duplicatesMadeBeforeTheDeletionAreBothRestored() async throws {
        let (store, _dir) = try makeStore()
        let a = try await store.insert(textSnapshot("doppelt")).item
        let b = try await store.insert(textSnapshot("doppelt"), options: InsertOptions(deduplicate: false)).item
        try store.delete([a.id], from: .history)
        try store.undoLastDeletion()
        #expect(Set(store.itemIDs(in: .history)) == [a.id, b.id])
        _ = _dir
    }

    // MARK: Large deletions

    @Test func largeDeletionsOnlyChangeMembershipAndTheSweepYields() async throws {
        let (store, _dir) = try makeStore()
        try fill(store, count: 3_000)
        let all = store.itemIDs(in: .history)
        let clock = ContinuousClock()

        let deleteTime = try clock.measure { try store.delete(all, from: .history) }
        #expect(store.count(in: .history) == 0)
        let undoTime = try clock.measure { try store.undoLastDeletion() }
        #expect(store.itemIDs(in: .history) == all)
        let eraseTime = try clock.measure { try store.eraseHistory() }
        #expect(store.count(in: .history) == 0)
        print("3000 items: delete \(deleteTime), undo \(undoTime), erase \(eraseTime)")

        // The rows are removed in small steps; other main-actor work runs in between.
        var ticks = 0
        let ticker = Task { @MainActor in
            while !Task.isCancelled {
                ticks += 1
                await Task.yield()
            }
        }
        await store.waitForSweep()
        ticker.cancel()
        #expect(ticks > 3_000 / ItemStore.sweepBatchSize, "the sweep let other work run between its steps")
        #expect(try store.db.scalarInt("SELECT COUNT(*) FROM items") == 0)
        _ = _dir
    }

    @Test func retentionMarksAtOnceAndSweepsLater() async throws {
        let (store, _dir) = try makeStore()
        let old = Date().addingTimeInterval(-40 * 86_400)
        _ = try await store.insert(textSnapshot("alt"), options: InsertOptions(createdAt: old))
        let fresh = try await store.insert(textSnapshot("neu")).item
        let cutoff = try #require(RetentionPeriod.month.cutoff(from: Date()))
        #expect(try store.purgeHistory(olderThan: cutoff).deleted == 1)
        #expect(store.itemIDs(in: .history) == [fresh.id])
        #expect(await store.stats().itemCount == 1)
        await store.collectGarbage()
        #expect(try store.db.scalarInt("SELECT COUNT(*) FROM items") == 1)
        _ = _dir
    }

    // MARK: Undo history

    @Test func undoTokensExpireAndTheirItemsAreRemoved() async throws {
        let (store, _dir) = try makeStore()
        let big = Data((0..<40_000).map { UInt8($0 % 241) })
        let item = try await store.insert(snapshot([("com.example.big", big)])).item
        let ref = try #require(store.representations(of: item.id).first?.blobRef)
        try store.delete([item.id], from: .history)
        #expect(store.canUndoDeletion)

        await store.collectGarbage(gracePeriod: 0)
        #expect(store.blobStore.contains(ref), "kept while the deletion can be undone")

        let start = Date()
        store.now = { start.addingTimeInterval(ItemStore.undoLifetime + 1) }
        await store.collectGarbage(gracePeriod: 600)
        #expect(!store.canUndoDeletion)
        #expect(try store.undoLastDeletion().isEmpty)
        #expect(!store.blobStore.contains(ref), "removed once the undo time is over")
        #expect(try store.db.scalarInt("SELECT COUNT(*) FROM items") == 0)
        _ = _dir
    }

    @Test func tokensBeyondTheLimitFreeTheirItems() async throws {
        let (store, _dir) = try makeStore()
        var ids: [ItemID] = []
        for index in 0...ItemStore.undoLimit {
            ids.append(try await store.insert(textSnapshot("Eintrag \(index)")).item.id)
        }
        for id in ids { try store.delete([id], from: .history) }
        await store.waitForSweep()
        #expect(try store.db.scalarInt("SELECT COUNT(*) FROM items") == Int64(ItemStore.undoLimit))
        _ = _dir
    }

    // MARK: File size

    @Test func newDatabasesUseIncrementalVacuumAndShrinkAfterErase() async throws {
        let (store, _dir) = try makeStore()
        #expect(try store.db.scalarInt("PRAGMA auto_vacuum") == 2)
        #expect(try store.db.scalarInt("PRAGMA journal_size_limit") == Int64(Database.journalSizeLimit))
        try fill(store, count: 1_500, textLength: 3_000)
        let path = store.location.databaseURL.path
        try store.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        let before = try fileSize(path)
        try store.eraseHistory()
        await store.collectGarbage()
        let after = try fileSize(path)
        let free = try #require(try store.db.scalarInt("PRAGMA freelist_count"))
        print("database \(before) → \(after) bytes, free pages \(free), wal \(try fileSize(path + "-wal"))")
        #expect(after < before / 2)
        #expect(free < 64)
        #expect(try fileSize(path + "-wal") <= Database.journalSizeLimit)
        _ = _dir
    }

    @Test func existingDatabasesAreConvertedOnce() throws {
        let dir = TempDir()
        let location = DataLocation(root: dir.url)
        try location.prepare()
        var handle: OpaquePointer?
        #expect(sqlite3_open(location.databaseURL.path, &handle) == SQLITE_OK)
        #expect(sqlite3_exec(handle, "PRAGMA auto_vacuum = NONE; CREATE TABLE vorher (x)", nil, nil, nil) == SQLITE_OK)
        sqlite3_close(handle)

        let store = try ItemStore(location: location)
        #expect(try store.db.scalarInt("PRAGMA auto_vacuum") == 2)
    }

    // MARK: Blob files

    @Test func leasedFilesSurviveGarbageCollection() throws {
        let dir = TempDir()
        let blobs = BlobStore(directory: dir.url)
        let data = Data((0..<20_000).map { UInt8($0 % 13) })
        let ref = try blobs.write(data, lease: true)
        #expect(blobs.collectGarbage(referenced: [], gracePeriod: 0).removedFiles == 0)
        #expect(blobs.removeUnlessLeased([ref]).removedFiles == 0)
        // A second capture of the same content takes a second lease.
        _ = try blobs.write(data, lease: true)
        blobs.release([ref])
        #expect(blobs.isLeased(ref))
        blobs.release([ref])
        #expect(!blobs.isLeased(ref))
        #expect(blobs.removeUnlessLeased([ref]).removedFiles == 1)
        #expect(!blobs.contains(ref))
    }

    @Test func insertReleasesItsLeases() async throws {
        let (store, _dir) = try makeStore()
        let big = Data((0..<40_000).map { UInt8($0 % 241) })
        let prepared = try store.preparer.prepareNow(snapshot([("com.example.big", big)]))
        let ref = try #require(prepared.leases.first)
        #expect(store.blobStore.isLeased(ref))
        _ = try store.insert(prepared)
        #expect(!store.blobStore.isLeased(ref))
        // De-duplicated content releases too.
        let again = try store.preparer.prepareNow(snapshot([("com.example.big", big)]))
        _ = try store.insert(again)
        #expect(!store.blobStore.isLeased(ref))
        _ = _dir
    }

    @Test func staleTempFilesAreCollectedAndCounted() throws {
        let dir = TempDir()
        let blobs = BlobStore(directory: dir.url)
        let sub = dir.url.appendingPathComponent("ab", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let stale = sub.appendingPathComponent(".\(String(repeating: "a", count: 64)).\(UUID().uuidString).tmp")
        let fresh = sub.appendingPathComponent(".\(String(repeating: "b", count: 64)).\(UUID().uuidString).tmp")
        try Data(count: 1_000).write(to: stale)
        try Data(count: 500).write(to: fresh)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-2 * BlobStore.staleTempFileAge)], ofItemAtPath: stale.path
        )
        #expect(blobs.totalSize() == 1_500)
        let result = blobs.collectGarbage(referenced: [], gracePeriod: 0)
        #expect(result.removedFiles == 1)
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(FileManager.default.fileExists(atPath: fresh.path), "a write in progress is kept")
    }

    @Test func failedWriteLeavesNoTempFile() throws {
        let dir = TempDir()
        let blobs = BlobStore(directory: dir.url)
        let data = Data((0..<20_000).map { UInt8($0 % 17) })
        let ref = BlobRef(rawValue: BlobStore.sha256Hex(data))
        // The target path is taken by a directory, so the final rename fails.
        try FileManager.default.createDirectory(at: blobs.url(for: ref).appendingPathComponent("x"), withIntermediateDirectories: true)
        #expect(throws: (any Error).self) { try blobs.write(data, lease: true) }
        #expect(blobs.tempFiles().isEmpty)
        #expect(!blobs.isLeased(ref))
    }

    // MARK: Plain text

    @Test func plainTextPasteKeepsContentOfAnUnknownType() async throws {
        let (store, _dir) = try makeStore()
        let unknown = try await store.insert(snapshot([("com.example.private-format", Data("BINARY".utf8))])).item
        let text = try await store.insert(textSnapshot("Hallo")).item
        let pb = makePasteboard()
        defer { pb.releaseGlobally() }
        let service = PasteService(store: store, pasteboard: pb)
        #expect(service.content(for: [unknown.id], plainText: true).map(\.types) == [["com.example.private-format"]])
        let several = service.content(for: [text.id, unknown.id], plainText: true)
        #expect(several.count == 2)
        #expect(several.first?.data(for: PasteboardTypes.utf8PlainText) == Data("Hallo".utf8))
        #expect(several.last?.types == ["com.example.private-format"])
        _ = _dir
    }

    @Test func plainTextOfALinkKeepsTheCopiedText() async throws {
        let (store, _dir) = try makeStore()
        let original = "https://de.wikipedia.org/wiki/Müller_(Familienname)"
        let item = try await store.insert(textSnapshot(original)).item
        #expect(item.kind == .link)
        let pb = makePasteboard()
        defer { pb.releaseGlobally() }
        let service = PasteService(store: store, pasteboard: pb)
        func text(_ items: [PasteboardSnapshot.Item]) -> String? {
            items.first?.data(for: PasteboardTypes.utf8PlainText).flatMap { String(data: $0, encoding: .utf8) }
        }
        #expect(text(service.content(for: [item.id], plainText: true)) == original)
        let other = try await store.insert(textSnapshot("Notiz")).item
        #expect(text(service.content(for: [item.id, other.id], plainText: false)) == original + "\nNotiz")
        _ = _dir
    }

    // MARK: Data dir in use

    @Test func anOpenStoreMarksTheDataDirAsInUse() throws {
        let dir = TempDir()
        let location = DataLocation(root: dir.url)
        do {
            let store = try ItemStore(location: location)
            #expect(location.isInUse())
            let second = try ItemStore(location: location)   // a second store in the same process still opens
            _ = (store, second)
        }
        #expect(!location.isInUse())
    }

    // MARK: Deleted rows stay invisible

    @Test func deletedItemsAreInvisibleUntilSwept() async throws {
        let (store, _dir) = try makeStore()
        let image = try await store.insert(snapshot([(PasteboardTypes.png, makePNG(width: 8, height: 8))]),
                                           options: InsertOptions(source: testSource)).item
        let link = try await store.insert(textSnapshot("https://example.com/weg")).item
        try store.delete([image.id, link.id], from: .history)
        #expect(store.item(image.id) == nil)
        #expect(store.items([image.id, link.id]).isEmpty)
        #expect(store.itemsNeedingOCR().isEmpty)
        #expect(store.itemsNeedingLinkMetadata().isEmpty)
        #expect(store.sourceApps().isEmpty)
        #expect(await store.stats().itemCount == 0)
        #expect(store.item(image.id) == nil)
        _ = _dir
    }

    @Test func deletedItemsStayDeletedWhenCopiedBumpedOrPinned() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "Arbeit", color: .blue)
        let item = try await store.insert(textSnapshot("weg damit"), options: InsertOptions(title: "Alt")).item
        try store.delete([item.id], from: .history)

        #expect(try store.bump([item.id]).isEmpty, "an own-write marker of a deleted item is not a bump")
        try store.pin([item.id], to: board.id)
        #expect(store.count(in: .pinboard(board.id)) == 0)
        #expect(store.item(item.id) == nil)

        // Copying the same content again makes a new item instead of bringing the deleted one back.
        let again = try await store.insert(textSnapshot("weg damit"))
        #expect(again.isNew)
        #expect(again.item.id != item.id && again.item.title == nil)
        #expect(store.items(in: .history).map(\.id) == [again.item.id])
        _ = _dir
    }

    @Test func undoMergesSeveralDeletedCopiesIntoOneItem() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "Arbeit", color: .blue)
        let a = try await store.insert(textSnapshot("zweimal"), options: InsertOptions(pinboardID: board.id)).item
        let b = try await store.insert(textSnapshot("zweimal"), options: InsertOptions(deduplicate: false)).item
        try store.delete([a.id, b.id], from: nil)
        let again = try await store.insert(textSnapshot("zweimal")).item
        #expect(try store.undoLastDeletion() == [again.id])
        #expect(store.itemIDs(in: .history) == [again.id])
        #expect(store.item(again.id)?.pinboardID == board.id, "the pin of the first copy is kept")
        await store.waitForSweep()
        #expect(try store.db.scalarInt("SELECT COUNT(*) FROM items") == 1)
        _ = _dir
    }

    // MARK: Helpers

    /// Inserts `count` text items in one transaction (copy dates spread over 90 days).
    private func fill(_ store: ItemStore, count: Int, textLength: Int = 200) throws {
        let start = Date().addingTimeInterval(-90 * 86_400)
        let filler = String(repeating: "Rechnung Angebot Termin ", count: textLength / 24 + 1)
        try store.db.transaction {
            for index in 0..<count {
                let date = start.addingTimeInterval(Double(index) * 60)
                let prepared = try store.preparer.prepareNow(textSnapshot("\(index) " + filler.prefix(textLength)))
                _ = try store.insert(prepared, options: InsertOptions(createdAt: date, deduplicate: false))
            }
        }
    }

    private func fileSize(_ path: String) throws -> Int {
        (try FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
    }
}
