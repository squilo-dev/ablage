import AppKit
import Testing
@testable import AblageCore

@Suite("ItemStore")
@MainActor
struct StoreTests {
    @Test func schemaAndReopen() throws {
        let dir = TempDir()
        let location = DataLocation(root: dir.url)
        do {
            let store = try ItemStore(location: location)
            #expect(store.schemaVersion == Schema.currentVersion)
            _ = try store.insert(try store.preparer.prepareNow(textSnapshot("bleibt")))
        }
        let reopened = try ItemStore(location: location)
        #expect(reopened.count(in: .history) == 1)
        #expect(reopened.items(in: .history).first?.text == "bleibt")
    }

    @Test func insertStoresFieldsAndRepresentations() async throws {
        let (store, _dir) = try makeStore()
        let result = try await store.insert(
            snapshot([(PasteboardTypes.rtf, rtfData("Fett")), (PasteboardTypes.utf8PlainText, Data("Fett".utf8))]),
            options: InsertOptions(source: testSource, title: "  Titel  ")
        )
        let item = result.item
        #expect(result.isNew)
        #expect(item.kind == .text)
        #expect(item.isRichText)
        #expect(item.title == "Titel")
        #expect(item.sourceApp?.bundleID == testSource.bundleID)
        #expect(item.sourceApp?.name == testSource.name)
        #expect(item.inHistory)
        #expect(item.charCount == 4)
        let snap = try #require(store.snapshot(of: item.id))
        #expect(snap.items.count == 1)
        #expect(snap.items[0].types == [PasteboardTypes.rtf, PasteboardTypes.utf8PlainText])
        _ = _dir
    }

    @Test func deduplicationBumpsToFront() async throws {
        let (store, _dir) = try makeStore()
        var clock = Date(timeIntervalSince1970: 1_000_000)
        store.now = { clock }
        let first = try await store.insert(textSnapshot("Hallo")).item
        clock += 10
        _ = try await store.insert(textSnapshot("Welt"))
        clock += 10
        let again = try await store.insert(textSnapshot("Hallo"))
        guard case .bumped(let bumped) = again else {
            Issue.record("expected bump, got \(again)")
            return
        }
        #expect(bumped.id == first.id)
        #expect(bumped.lastCopiedAt == clock)
        #expect(store.count(in: .history) == 2)
        #expect(store.items(in: .history).map(\.text) == ["Hallo", "Welt"])
        _ = _dir
    }

    @Test func deduplicationReturnsPinnedOnlyItemToHistory() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "Arbeit", color: .blue)
        let pinned = try await store.insert(textSnapshot("Vorlage"), options: InsertOptions(inHistory: false, pinboardID: board.id)).item
        #expect(!pinned.inHistory)
        #expect(store.count(in: .history) == 0)
        let result = try await store.insert(textSnapshot("Vorlage"))
        #expect(result.item.id == pinned.id)
        #expect(result.item.inHistory)
        #expect(result.item.pinboardID == board.id)
        _ = _dir
    }

    @Test func ownWriteBumpOrder() async throws {
        let (store, _dir) = try makeStore()
        var clock = Date(timeIntervalSince1970: 5_000_000)
        store.now = { clock }
        let a = try await store.insert(textSnapshot("A")).item
        clock += 1
        let b = try await store.insert(textSnapshot("B")).item
        clock += 1
        let c = try await store.insert(textSnapshot("C")).item
        #expect(store.items(in: .history).map(\.text) == ["C", "B", "A"])
        let bumped = try store.bump([a.id, b.id, UUID()])
        #expect(bumped == [a.id, b.id])
        #expect(store.items(in: .history).map(\.id) == [a.id, b.id, c.id])
        _ = _dir
    }

    @Test func pinUnpinAndMoveBetweenPinboards() async throws {
        let (store, _dir) = try makeStore()
        let p1 = try store.createPinboard(name: "Eins", color: .red)
        let p2 = try store.createPinboard(name: "Zwei", color: .green)
        let a = try await store.insert(textSnapshot("a")).item
        let b = try await store.insert(textSnapshot("b")).item
        let c = try await store.insert(textSnapshot("c")).item

        try store.pin([a.id], to: p1.id)
        try store.pin([b.id, c.id], to: p1.id)
        #expect(store.items(in: .pinboard(p1.id)).map(\.text) == ["b", "c", "a"])
        #expect(store.item(a.id)?.inHistory == true, "pinning keeps the item in the history")
        #expect(store.count(in: .history) == 3)

        // Pinning into another pinboard moves it.
        try store.pin([a.id], to: p2.id)
        #expect(store.item(a.id)?.pinboardID == p2.id)
        #expect(store.items(in: .pinboard(p1.id)).map(\.text) == ["b", "c"])
        #expect(store.items(in: .pinboard(p2.id)).map(\.text) == ["a"])

        // Pinning again into the same pinboard keeps the order.
        try store.pin([c.id], to: p1.id)
        #expect(store.items(in: .pinboard(p1.id)).map(\.text) == ["b", "c"])

        try store.unpin([a.id])
        let unpinned = try #require(store.item(a.id))
        #expect(unpinned.pinboardID == nil)
        #expect(unpinned.inHistory)
        #expect(store.count(in: .pinboard(p2.id)) == 0)
        _ = _dir
    }

    @Test func unpinPinnedOnlyItemReturnsToHistory() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "P", color: .pink)
        let item = try await store.insert(textSnapshot("nur angeheftet"), options: InsertOptions(inHistory: false, pinboardID: board.id)).item
        try store.unpin([item.id])
        #expect(store.item(item.id)?.inHistory == true)
        _ = _dir
    }

    @Test func reorderItemsInPinboard() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "P", color: .blue)
        var ids: [ItemID] = []
        for text in ["a", "b", "c", "d"] {
            ids.append(try await store.insert(textSnapshot(text), options: InsertOptions(pinboardID: board.id)).item.id)
        }
        #expect(store.items(in: .pinboard(board.id)).map(\.text) == ["d", "c", "b", "a"])
        try store.moveItems([ids[0]], in: board.id, to: 0)
        #expect(store.items(in: .pinboard(board.id)).map(\.text) == ["a", "d", "c", "b"])
        try store.moveItems([ids[0], ids[3]], in: board.id, to: 4)
        #expect(store.items(in: .pinboard(board.id)).map(\.text) == ["c", "b", "a", "d"])
        try store.reorderItems(in: board.id, orderedIDs: [ids[1], ids[0]])
        #expect(store.items(in: .pinboard(board.id)).map(\.text) == ["b", "a", "c", "d"])
        #expect(store.position(of: ids[2], in: .pinboard(board.id)) == 2)
        _ = _dir
    }

    @Test func pinboardCRUDAndOrder() throws {
        let (store, _dir) = try makeStore()
        let a = try store.createPinboard(name: "A", color: .red)
        let b = try store.createPinboard(name: "B", color: .green)
        let c = try store.createPinboard(name: "C", color: .blue)
        #expect(store.pinboards.map(\.name) == ["A", "B", "C"])
        try store.updatePinboard(b.id, name: "Beta", color: .purple)
        #expect(store.pinboard(b.id)?.name == "Beta")
        #expect(store.pinboard(b.id)?.color == .purple)
        try store.reorderPinboards([c.id, a.id])
        #expect(store.pinboards.map(\.name) == ["C", "A", "Beta"])
        try store.movePinboard(c.id, to: 2)
        #expect(store.pinboards.map(\.name) == ["A", "Beta", "C"])
        let imported = try store.createPinboard(name: "Import", color: .gray, importSourceID: "X")
        let again = try store.createPinboard(name: "Anders", color: .red, importSourceID: "X")
        #expect(imported.id == again.id)
        #expect(store.pinboards.count == 4)
        _ = _dir
    }

    @Test func deletePinboardKeepsHistoryItems() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "Weg", color: .orange)
        let both = try await store.insert(textSnapshot("im Verlauf"), options: InsertOptions(pinboardID: board.id)).item
        let pinnedOnly = try await store.insert(textSnapshot("nur Pinboard"), options: InsertOptions(inHistory: false, pinboardID: board.id)).item
        #expect(store.count(in: .pinboard(board.id)) == 2)
        try store.deletePinboard(board.id)
        #expect(store.pinboards.isEmpty)
        let kept = try #require(store.item(both.id))
        #expect(kept.inHistory)
        #expect(kept.pinboardID == nil)
        #expect(store.item(pinnedOnly.id) == nil)
        #expect(store.representations(of: pinnedOnly.id).isEmpty)
        _ = _dir
    }

    @Test func deleteSemantics() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "P", color: .blue)
        let pinned = try await store.insert(textSnapshot("angeheftet"), options: InsertOptions(pinboardID: board.id)).item
        let plain = try await store.insert(textSnapshot("normal")).item

        try store.delete([pinned.id, plain.id], from: .history)
        let stillPinned = try #require(store.item(pinned.id))
        #expect(!stillPinned.inHistory)
        #expect(stillPinned.pinboardID == board.id)
        #expect(store.item(plain.id) == nil)
        #expect(store.count(in: .history) == 0)

        try store.delete([pinned.id], from: .pinboard(board.id))
        #expect(store.item(pinned.id) == nil)
        _ = _dir
    }

    @Test func deleteUndoRestoresEverything() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "P", color: .blue)
        let big = Data((0..<50_000).map { UInt8($0 % 251) })
        let blobItem = try await store.insert(snapshot([
            (PasteboardTypes.utf8PlainText, Data("mit Blob".utf8)), ("com.example.big", big),
        ]), options: InsertOptions(source: testSource, title: "Groß")).item
        let pinned = try await store.insert(textSnapshot("angeheftet"), options: InsertOptions(pinboardID: board.id)).item
        let order = store.items(in: .history).map(\.id)

        let token = try #require(try store.delete([blobItem.id, pinned.id], from: .history))
        #expect(store.canUndoDeletion)
        #expect(token.itemIDs == [blobItem.id, pinned.id])
        #expect(store.count(in: .history) == 0)

        let restored = try store.undoLastDeletion()
        #expect(Set(restored) == [blobItem.id, pinned.id])
        #expect(!store.canUndoDeletion)
        #expect(store.items(in: .history).map(\.id) == order)
        let back = try #require(store.item(blobItem.id))
        #expect(back.title == "Groß")
        #expect(back.sourceApp?.bundleID == testSource.bundleID)
        #expect(store.snapshot(of: blobItem.id)?.firstData(for: "com.example.big") == big)
        #expect(store.item(pinned.id)?.inHistory == true)
        #expect(store.item(pinned.id)?.pinboardID == board.id)
        // Restored rows are searchable again (FTS triggers fired on re-insert).
        #expect(SearchEngine(store: store).search(SearchQuery(text: "Blob")).map(\.id) == [blobItem.id])
        _ = _dir
    }

    @Test func undoAfterPinboardDeletionReturnsToHistory() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "P", color: .blue)
        let item = try await store.insert(textSnapshot("x"), options: InsertOptions(inHistory: false, pinboardID: board.id)).item
        let token = try #require(try store.delete([item.id], from: .pinboard(board.id)))
        try store.deletePinboard(board.id)
        try store.undo(token)
        let back = try #require(store.item(item.id))
        #expect(back.pinboardID == nil)
        #expect(back.inHistory)
        _ = _dir
    }

    @Test func retentionAndEraseNeverTouchPinnedItems() async throws {
        let (store, _dir) = try makeStore()
        let now = Date()
        let old = now.addingTimeInterval(-40 * 86_400)
        let board = try store.createPinboard(name: "P", color: .blue)
        let oldPlain = try await store.insert(textSnapshot("alt"), options: InsertOptions(createdAt: old)).item
        let oldPinned = try await store.insert(textSnapshot("alt angeheftet"), options: InsertOptions(createdAt: old, pinboardID: board.id)).item
        let fresh = try await store.insert(textSnapshot("neu")).item
        let freshPinned = try await store.insert(textSnapshot("neu angeheftet"), options: InsertOptions(pinboardID: board.id)).item

        let cutoff = try #require(RetentionPeriod.month.cutoff(from: now))
        #expect(store.historyCount(olderThan: cutoff) == 2)
        let purge = try store.purgeHistory(olderThan: cutoff)
        #expect(purge == PurgeResult(deleted: 1, removedFromHistory: 1))
        #expect(store.item(oldPlain.id) == nil)
        #expect(store.item(oldPinned.id)?.inHistory == false)
        #expect(store.item(oldPinned.id)?.pinboardID == board.id)
        #expect(store.item(fresh.id) != nil)

        let erase = try store.eraseHistory()
        #expect(erase == PurgeResult(deleted: 1, removedFromHistory: 1))
        #expect(store.count(in: .history) == 0)
        #expect(Set(store.itemIDs(in: .pinboard(board.id))) == [oldPinned.id, freshPinned.id])
        #expect(store.pinboards.count == 1)
        _ = _dir
    }

    @Test func retentionServiceUsesPreference() async throws {
        let (store, _dir) = try makeStore()
        let (defaults, defaultsDir) = makeDefaults()
        defer { _ = defaultsDir }
        let prefs = Preferences(defaults: defaults)
        prefs.retention = .day
        _ = try await store.insert(textSnapshot("zwei Tage alt"), options: InsertOptions(createdAt: Date().addingTimeInterval(-2 * 86_400)))
        _ = try await store.insert(textSnapshot("jetzt"))
        let service = RetentionService(store: store, preferences: prefs)
        #expect(service.itemsAffected(by: .day) == 1)
        #expect(service.itemsAffected(by: .forever) == 0)
        let result = await service.runOnce()
        #expect(result.deleted == 1)
        #expect(store.items(in: .history).map(\.text) == ["jetzt"])
        _ = _dir
    }

    @Test func titleOCRAndLinkMetadata() async throws {
        let (store, _dir) = try makeStore()
        let image = try await store.insert(snapshot([(PasteboardTypes.png, makePNG(width: 20, height: 10))])).item
        #expect(store.itemsNeedingOCR().map(\.id) == [image.id])
        try store.setOCRText("Rechnung 2026", for: image.id)
        #expect(store.itemsNeedingOCR().isEmpty)
        #expect(store.plainText(of: try #require(store.item(image.id))) == "Rechnung 2026")

        let link = try await store.insert(textSnapshot("https://example.com")).item
        #expect(store.itemsNeedingLinkMetadata().map(\.id) == [link.id])
        try store.setLinkMetadata(for: link.id, title: "Beispiel", iconData: makePNG(width: 16, height: 16), imageData: nil)
        let fetched = try #require(store.item(link.id))
        #expect(fetched.linkTitle == "Beispiel")
        #expect(fetched.linkIconRef != nil)
        #expect(fetched.linkFetchedAt != nil)
        #expect(store.itemsNeedingLinkMetadata().isEmpty)

        try store.setTitle("Mein Link", for: link.id)
        #expect(store.item(link.id)?.displayTitle == "Mein Link")
        try store.setTitle("   ", for: link.id)
        #expect(store.item(link.id)?.title == nil)
        #expect(store.item(link.id)?.displayTitle == "Link")
        _ = _dir
    }

    @Test func replaceContentReclassifies() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "P", color: .blue)
        let item = try await store.insert(textSnapshot("Entwurf"), options: InsertOptions(title: "Notiz", pinboardID: board.id)).item
        let edited = try await store.replaceContent(of: item.id, with: SnapshotBuilder.richText(
            NSAttributedString(string: "Fertig", attributes: [.font: NSFont.boldSystemFont(ofSize: 12)])
        ))
        #expect(edited.id == item.id)
        #expect(edited.text == "Fertig")
        #expect(edited.isRichText)
        #expect(edited.title == "Notiz")
        #expect(edited.pinboardID == board.id)
        #expect(edited.checksum != item.checksum)
        #expect(store.snapshot(of: item.id)?.firstData(for: PasteboardTypes.rtf) != nil)

        let asColor = try await store.replaceContent(of: item.id, with: try #require(SnapshotBuilder.color(hex: "#FF8800")))
        #expect(asColor.kind == .color)
        #expect(asColor.colorHex == "#FF8800")
        #expect(SearchEngine(store: store).search(SearchQuery(text: "Fertig")).isEmpty)
        _ = _dir
    }

    @Test func imageThumbnailAndSize() async throws {
        let (store, _dir) = try makeStore()
        let item = try await store.insert(snapshot([(PasteboardTypes.png, makePNG(width: 2000, height: 1000))])).item
        #expect(item.kind == .image)
        #expect(item.imageSize == PixelSize(width: 2000, height: 1000))
        let thumb = try #require(store.thumbnailData(of: item))
        let size = try #require(ImageProcessing.pixelSize(of: thumb, type: PasteboardTypes.png))
        #expect(size == PixelSize(width: 512, height: 256))
        #expect(store.primaryImage(of: item.id)?.type == PasteboardTypes.png)
        _ = _dir
    }

    @Test func pdfImageGetsThumbnail() async throws {
        let (store, _dir) = try makeStore()
        let item = try await store.insert(snapshot([(PasteboardTypes.pdf, makePDF(width: 300, height: 150))])).item
        #expect(item.kind == .image)
        #expect(item.imageSize == PixelSize(width: 300, height: 150))
        #expect(item.thumbnailRef != nil)
        _ = _dir
    }

    @Test func blobGarbageCollection() async throws {
        let (store, dir) = try makeStore()
        let big = Data((0..<40_000).map { UInt8($0 % 241) })
        let item = try await store.insert(snapshot([("com.example.big", big)])).item
        let reps = store.representations(of: item.id)
        let ref = try #require(reps.first?.blobRef)
        #expect(store.blobStore.contains(ref))
        let small = store.representations(of: try await store.insert(textSnapshot("klein")).item.id)
        if case .inline = small.first?.storage {} else { Issue.record("small payload should be inline") }

        // An orphan file: removed once older than the grace period, kept while fresh.
        let orphan = try store.blobStore.write(Data(repeating: 7, count: 20_000))
        var result = await store.collectGarbage(gracePeriod: 600)
        #expect(result.removedFiles == 0)
        #expect(store.blobStore.contains(orphan))

        try store.delete([item.id], from: .history)
        result = await store.collectGarbage(gracePeriod: 0)
        #expect(result.removedFiles == 1, "only the orphan; the deleted item's blob is protected by undo")
        #expect(!store.blobStore.contains(orphan))
        #expect(store.blobStore.contains(ref))

        store.clearUndoHistory()
        result = await store.collectGarbage(gracePeriod: 0)
        #expect(result.removedFiles == 1)
        #expect(!store.blobStore.contains(ref))
        _ = dir
    }

    @Test func sharedBlobSurvivesWhileReferenced() async throws {
        let (store, _dir) = try makeStore()
        let big = Data((0..<30_000).map { UInt8($0 % 199) })
        let a = try await store.insert(snapshot([("com.example.a", big)]), options: InsertOptions(deduplicate: false)).item
        let b = try await store.insert(snapshot([("com.example.a", big)]), options: InsertOptions(deduplicate: false)).item
        #expect(a.id != b.id)
        try store.delete([a.id], from: nil)
        store.clearUndoHistory()
        await store.collectGarbage(gracePeriod: 0)
        #expect(store.snapshot(of: b.id)?.firstData(for: "com.example.a") == big)
        _ = _dir
    }

    @Test func statsCountItemsAndBytes() async throws {
        let (store, _dir) = try makeStore()
        let board = try store.createPinboard(name: "P", color: .blue)
        _ = try await store.insert(textSnapshot("eins"))
        _ = try await store.insert(snapshot([("com.example.big", Data(count: 20_000))]), options: InsertOptions(pinboardID: board.id))
        let stats = await store.stats()
        #expect(stats.itemCount == 2)
        #expect(stats.historyCount == 2)
        #expect(stats.pinnedCount == 1)
        #expect(stats.pinboardCount == 1)
        #expect(stats.contentBytes == 20_004)
        #expect(stats.blobBytes == 20_000)
        #expect(stats.databaseBytes > 0)
        _ = _dir
    }

    @Test func importSourceIDIsIdempotent() async throws {
        let (store, _dir) = try makeStore()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let first = try await store.insert(textSnapshot("aus Paste"), options: InsertOptions(createdAt: date, importSourceID: "PASTE-1"))
        let second = try await store.insert(textSnapshot("aus Paste"), options: InsertOptions(importSourceID: "PASTE-1"))
        #expect(first.isNew)
        guard case .alreadyImported(let existing) = second else {
            Issue.record("expected alreadyImported")
            return
        }
        #expect(existing.id == first.item.id)
        #expect(existing.createdAt == date)
        #expect(existing.lastCopiedAt == date)
        #expect(store.count(in: .history) == 1)

        // Importing content that already exists merges it and records the source id.
        let captured = try await store.insert(textSnapshot("schon da")).item
        let merged = try await store.insert(textSnapshot("schon da"), options: InsertOptions(createdAt: date, importSourceID: "PASTE-2"))
        #expect(merged.item.id == captured.id)
        #expect(merged.item.importSourceID == "PASTE-2")
        #expect(merged.item.lastCopiedAt == captured.lastCopiedAt, "an older import does not move the item")
        if case .alreadyImported = try await store.insert(textSnapshot("schon da"), options: InsertOptions(importSourceID: "PASTE-2")) {} else {
            Issue.record("re-import must be idempotent")
        }
        _ = _dir
    }

    @Test func changeNotifications() async throws {
        let (store, _dir) = try makeStore()
        let stream = store.changes()
        let start = store.revision
        let item = try await store.insert(textSnapshot("neu")).item
        try store.setTitle("T", for: item.id)
        try store.delete([item.id], from: .history)
        #expect(store.revision == start + 3)
        var kinds: [StoreChange.Kind] = []
        for await change in stream {
            kinds.append(change.kind)
            if kinds.count == 3 { break }
        }
        #expect(kinds == [.inserted, .updated, .removed])
        _ = _dir
    }

    @Test func observationTracksReads() async throws {
        let (store, _dir) = try makeStore()
        final class Flag: @unchecked Sendable { var fired = false }
        let flag = Flag()
        withObservationTracking {
            _ = store.items(in: .history)
        } onChange: {
            flag.fired = true
        }
        _ = try await store.insert(textSnapshot("x"))
        #expect(flag.fired)
        _ = _dir
    }

    @Test func appsTable() throws {
        let (store, _dir) = try makeStore()
        try store.upsertApp(AppInfo(bundleID: "com.example.app", name: "Beispiel", iconPNG: Data([1, 2]), headerColorHex: "#112233"))
        #expect(store.app("com.example.app")?.headerColorHex == "#112233")
        try store.upsertApp(AppInfo(bundleID: "com.example.app", name: "Beispiel 2"))
        #expect(store.app("com.example.app")?.name == "Beispiel 2")
        #expect(store.apps().count == 1)
        _ = _dir
    }
}
