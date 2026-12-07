import AppKit
import Testing
@testable import AblageCore

/// A pasteboard for tests: copies with per-type data and delivery delays, like apps that provide data lazily.
final class ScriptedPasteboard: PasteboardSource, @unchecked Sendable {
    struct Entry {
        var type: String
        var data: Data
        /// Time the "app" needs to deliver this type.
        var delay: TimeInterval = 0
    }

    private let lock = NSLock()
    private var count = 0
    private var items: [[Entry]] = []
    private var requested: [String] = []

    var changeCount: Int { lock.withLock { count } }
    /// Types requested so far, in order.
    var requestedTypes: [String] { lock.withLock { requested } }

    func copy(_ items: [[Entry]]) {
        lock.withLock {
            count += 1
            self.items = items
        }
    }

    func copyText(_ text: String) {
        copy([[Entry(type: PasteboardTypes.utf8PlainText, data: Data(text.utf8))]])
    }

    func currentGeneration() -> PasteboardGeneration? {
        lock.withLock {
            guard !items.isEmpty else { return nil }
            let generation = count
            let content = items
            return PasteboardGeneration(changeCount: generation, itemTypes: content.map { $0.map(\.type) }) { [weak self] index, type in
                guard let self, let entry = content[index].first(where: { $0.type == type }) else { return nil }
                self.lock.withLock { self.requested.append(type) }
                if entry.delay > 0 { Thread.sleep(forTimeInterval: entry.delay) }
                // Like NSPasteboardItem: data of a replaced copy is gone.
                return self.changeCount == generation ? entry.data : nil
            }
        }
    }
}

private func text(_ string: String, delay: TimeInterval = 0) -> ScriptedPasteboard.Entry {
    .init(type: PasteboardTypes.utf8PlainText, data: Data(string.utf8), delay: delay)
}

@Suite("Erfassung: langsame Apps, schnelle Kopien, mehrteilige Kopien", .serialized)
@MainActor
struct CaptureRobustnessTests {
    let fastReader = PasteboardReader(timeout: .milliseconds(300), typeTimeout: .milliseconds(150), contentTimeout: .seconds(5))

    // MARK: Reader

    @Test func textDeliveredSlowlyIsWaitedFor() async throws {
        let pasteboard = ScriptedPasteboard()
        pasteboard.copy([[text("Große Tabelle", delay: 1.0)]])
        let outcome = await fastReader.read(pasteboard, expecting: pasteboard.changeCount)
        guard case .snapshot(let snapshot) = outcome else {
            Issue.record("expected a snapshot, got \(outcome)")
            return
        }
        #expect(ContentClassifier.plainText(in: snapshot) == "Große Tabelle")
        #expect(!snapshot.isPartial)
    }

    @Test func slowContentReadEndsWhenTheNextCopyArrives() async throws {
        let pasteboard = ScriptedPasteboard()
        pasteboard.copy([[text("langsam", delay: 3)]])
        let count = pasteboard.changeCount
        Task.detached {
            try? await Task.sleep(for: .milliseconds(300))
            pasteboard.copyText("neu")
        }
        let start = Date()
        let outcome = await fastReader.read(pasteboard, expecting: count)
        #expect(Date().timeIntervalSince(start) < 1.5, "the newer copy must not wait for the slow one")
        guard case .changedDuringRead = outcome else {
            Issue.record("expected changedDuringRead, got \(outcome)")
            return
        }
    }

    @Test func contentThatNeverArrivesTimesOut() async throws {
        let pasteboard = ScriptedPasteboard()
        pasteboard.copy([[text("zu spät", delay: 2)]])
        let reader = PasteboardReader(timeout: .milliseconds(300), typeTimeout: .milliseconds(150), contentTimeout: .milliseconds(400))
        let start = Date()
        let outcome = await reader.read(pasteboard, expecting: pasteboard.changeCount)
        #expect(Date().timeIntervalSince(start) < 1.5)
        guard case .timedOut = outcome else {
            Issue.record("expected timedOut, got \(outcome)")
            return
        }
    }

    @Test func fileListIsCompleteWhenIconsAreSlow() async throws {
        let pasteboard = ScriptedPasteboard()
        let urls = (0..<100).map { URL(fileURLWithPath: "/tmp/datei-\($0).txt") }
        pasteboard.copy(urls.map { url in [
            .init(type: PasteboardTypes.fileURL, data: Data(url.absoluteString.utf8)),
            .init(type: "com.apple.icns", data: Data(count: 64), delay: 0.02),
        ] })
        let outcome = await fastReader.read(pasteboard, expecting: pasteboard.changeCount)
        guard case .snapshot(let snapshot) = outcome else {
            Issue.record("expected a snapshot, got \(outcome)")
            return
        }
        let classification = ContentClassifier.classify(snapshot)
        #expect(classification.kind == .file)
        #expect(classification.fileURLs.map(\.path) == urls.map(\.path), "every file of the copy is kept")
        #expect(snapshot.isPartial, "100 × 20 ms of icons do not fit into the budget")
    }

    @Test func stuckTypeIsSkippedAndLaterTypesAreStillRead() async throws {
        let pasteboard = ScriptedPasteboard()
        pasteboard.copy([[
            text("Text"),
            .init(type: "com.example.stuck", data: Data("spät".utf8), delay: 2),
            .init(type: "com.example.after", data: Data("danach".utf8)),
        ]])
        let reader = PasteboardReader(timeout: .seconds(1.5), typeTimeout: .milliseconds(150), contentTimeout: .seconds(5))
        let start = Date()
        let outcome = await reader.read(pasteboard, expecting: pasteboard.changeCount)
        #expect(Date().timeIntervalSince(start) < 1.0)
        guard case .snapshot(let snapshot) = outcome else {
            Issue.record("expected a snapshot, got \(outcome)")
            return
        }
        #expect(snapshot.allTypes == [PasteboardTypes.utf8PlainText, "com.example.after"])
        #expect(snapshot.skippedTypes == ["com.example.stuck"])
        #expect(snapshot.isPartial)
    }

    @Test func derivedTextTypesAndTheRemoteFlagAreNotRead() async throws {
        let pasteboard = ScriptedPasteboard()
        pasteboard.copy([[
            .init(type: PasteboardTypes.rtf, data: rtfData("Hallo")),
            .init(type: PasteboardTypes.utf16ExternalPlainText, data: "Hallo".data(using: .utf16)!, delay: 2),
            text("Hallo"),
            .init(type: PasteboardTypes.remoteClipboard, data: Data([1])),
        ]])
        let outcome = await fastReader.read(pasteboard, expecting: pasteboard.changeCount)
        guard case .snapshot(let snapshot) = outcome else {
            Issue.record("expected a snapshot, got \(outcome)")
            return
        }
        #expect(!pasteboard.requestedTypes.contains(PasteboardTypes.utf16ExternalPlainText))
        #expect(!pasteboard.requestedTypes.contains(PasteboardTypes.remoteClipboard))
        #expect(snapshot.allTypes == [PasteboardTypes.rtf, PasteboardTypes.utf8PlainText])
        #expect(!snapshot.isPartial)
        #expect(snapshot.isRemote)
    }

    @Test func readPlanPutsContentOfAllItemsFirst() {
        let plan = PasteboardReadPlan(itemTypes: [
            [PasteboardTypes.fileURL, "com.apple.icns", PasteboardTypes.utf8PlainText],
            [PasteboardTypes.fileURL, "com.apple.icns", PasteboardTypes.utf8PlainText],
            [PasteboardTypes.png, PasteboardTypes.tiff],
            ["com.example.private"],
        ])
        let content = plan.requests.prefix(plan.contentCount).map { "\($0.item):\($0.type)" }
        #expect(content == [
            "0:public.file-url", "0:public.utf8-plain-text",
            "1:public.file-url", "1:public.utf8-plain-text",
            "2:public.png",
            "3:com.example.private",
        ])
        let secondary = plan.requests.dropFirst(plan.contentCount).map { "\($0.item):\($0.type)" }
        #expect(secondary == ["2:public.tiff", "0:com.apple.icns", "1:com.apple.icns"])
    }

    // MARK: Monitor

    @Test func copiesDuringASlowReadKeepTheirContentAndApp() async throws {
        let (store, _dir) = try makeStore()
        let named = makePasteboard()
        defer { named.releaseGlobally() }
        let pasteboard = ScriptedPasteboard()
        let monitor = ClipboardMonitor(pasteboard: named, store: store, reader: PasteboardReader(contentTimeout: .seconds(10)),
                                       interval: .milliseconds(40), source: pasteboard)
        var front = "A"
        monitor.sourceAppProvider = { SourceApp(bundleID: "test.\(front)", name: "App\(front)") }
        monitor.start()
        defer { monitor.stop() }

        // A: the app renders a secondary type slowly. B and C are copied while A is still being read.
        pasteboard.copy([[text("A-Text"), .init(type: "com.example.slow", data: Data(count: 8), delay: 1.5)]])
        try await Task.sleep(for: .milliseconds(300))
        front = "B"
        pasteboard.copyText("B-Text")
        try await Task.sleep(for: .milliseconds(300))
        front = "C"
        pasteboard.copyText("C-Text")
        for _ in 0..<100 where store.count(in: .history) < 3 {
            try await Task.sleep(for: .milliseconds(50))
        }
        await monitor.checkNow()
        let items = store.items(in: .history)
        #expect(items.map(\.text) == ["C-Text", "B-Text", "A-Text"])
        #expect(items.map { $0.sourceApp?.name } == ["AppC", "AppB", "AppA"])
        _ = _dir
    }

    @Test func aChangeIsNotStoredWithContentOfALaterCopy() async throws {
        let (store, _dir) = try makeStore()
        let named = makePasteboard()
        defer { named.releaseGlobally() }
        let pasteboard = ScriptedPasteboard()
        let monitor = ClipboardMonitor(pasteboard: named, store: store, source: pasteboard)
        var front = "A"
        monitor.sourceAppProvider = { SourceApp(bundleID: "test.\(front)", name: "App\(front)") }

        // The change is seen while A is on the pasteboard, but B replaces it before A could be read.
        pasteboard.copyText("A-Text")
        monitor.poll()
        front = "B"
        pasteboard.copyText("B-Text")
        monitor.poll()
        await monitor.checkNow()
        let items = store.items(in: .history)
        #expect(items.map(\.text) == ["B-Text"])
        #expect(items.first?.sourceApp?.name == "AppB", "B's content must not be stored under A's app")
        _ = _dir
    }

    @Test func universalClipboardContentHasNoSourceApp() async throws {
        let (store, _dir) = try makeStore()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let monitor = ClipboardMonitor(pasteboard: pasteboard, store: store)
        monitor.sourceAppProvider = { testSource }
        let item = NSPasteboardItem()
        item.setString("https://github.com/", forType: .string)
        item.setData(Data([1]), forType: NSPasteboard.PasteboardType(PasteboardTypes.remoteClipboard))
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        await monitor.checkNow()

        let stored = try #require(store.items(in: .history).first)
        #expect(stored.kind == .link)
        #expect(stored.sourceApp == nil, "content from another device is not credited to the app in front")
        #expect(!store.representations(of: stored.id).contains { $0.type == PasteboardTypes.remoteClipboard })

        // Pasting it from Ablage must not mark Ablage's write as remote (Universal Clipboard keeps working).
        let target = makePasteboard()
        defer { target.releaseGlobally() }
        var snapshot = try #require(store.snapshot(of: stored.id))
        snapshot.items[0].representations.append(.init(type: PasteboardTypes.remoteClipboard, data: Data([1])))
        PasteboardWriter.write(snapshot.items, markerIDs: [stored.id], to: target)
        #expect(target.types?.map(\.rawValue).contains(PasteboardTypes.remoteClipboard) == false)
        _ = _dir
    }

    @Test func copyRestoredAfterUniversalClipboardDoesNotJumpToTheFront() async throws {
        let (store, _dir) = try makeStore()
        var clock = Date(timeIntervalSince1970: 7_000_000)
        store.now = { clock }
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let monitor = ClipboardMonitor(pasteboard: pasteboard, store: store)
        monitor.sourceAppProvider = { testSource }
        func copy(_ text: String, remote: Bool = false) async {
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            if remote { item.setData(Data([1]), forType: NSPasteboard.PasteboardType(PasteboardTypes.remoteClipboard)) }
            pasteboard.clearContents()
            pasteboard.writeObjects([item])
            await monitor.checkNow()
            clock += 10
        }
        func paste(_ text: String) async throws {
            let item = try #require(store.items(in: .history).first { $0.text == text })
            PasteboardWriter.write(try #require(store.snapshot(of: item.id)).items, markerIDs: [item.id], to: pasteboard)
            await monitor.checkNow()
            clock += 10
        }
        func history() -> [String] { store.items(in: .history).map(\.text) }

        await copy("Davor")
        await copy("Dateien")
        await copy("Vom iPhone", remote: true)
        // The remote content expired: macOS puts the local copy back. Nobody copied it again.
        await copy("Dateien")
        #expect(history() == ["Vom iPhone", "Dateien", "Davor"])
        // A real copy of the same content afterwards moves it to the front as usual.
        await copy("Dateien")
        #expect(history() == ["Dateien", "Vom iPhone", "Davor"])

        // Same for a paste from Ablage that was on the pasteboard before the remote content.
        try await paste("Davor")
        await copy("Noch einmal vom iPhone", remote: true)
        try await paste("Davor")
        #expect(history().first == "Noch einmal vom iPhone")
        // A different local copy right after remote content is stored normally.
        await copy("Später vom iPhone", remote: true)
        await copy("Neu am Mac")
        #expect(history().prefix(2) == ["Neu am Mac", "Später vom iPhone"])
        _ = _dir
    }

    @Test func skippedRestoreAfterUniversalClipboardReleasesItsBlobLeases() async throws {
        let (store, _dir) = try makeStore()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let monitor = ClipboardMonitor(pasteboard: pasteboard, store: store)
        monitor.sourceAppProvider = { testSource }
        func copy(_ text: String, remote: Bool = false) async {
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            if remote { item.setData(Data([1]), forType: NSPasteboard.PasteboardType(PasteboardTypes.remoteClipboard)) }
            pasteboard.clearContents()
            pasteboard.writeObjects([item])
            await monitor.checkNow()
        }
        // Larger than the inline limit, so the text is stored as a file and leased while it is prepared.
        let large = String(repeating: "Protokoll ", count: BlobStore.inlineThreshold / 5)
        await copy(large)
        await copy("Vom iPhone", remote: true)
        await copy(large)   // macOS restores the local copy: not stored again
        let item = try #require(store.items(in: .history).first { $0.text == large })
        let refs = store.representations(of: item.id).compactMap { rep -> BlobRef? in
            if case .blob(let ref) = rep.storage { return ref }
            return nil
        }
        #expect(!refs.isEmpty)
        #expect(refs.allSatisfy { !store.blobStore.isLeased($0) })
        _ = _dir
    }

    // MARK: Multi-item copies

    @Test func multiItemTextUsesEveryItem() async throws {
        let (store, _dir) = try makeStore()
        let lines = ["Kopf", "Zeile eins", "Zeile zwei"]
        let snapshot = PasteboardSnapshot(items: lines.map {
            PasteboardSnapshot.Item(representations: [.init(type: PasteboardTypes.utf8PlainText, data: Data($0.utf8))])
        })
        let item = try await store.insert(snapshot).item
        #expect(item.text == "Kopf\nZeile eins\nZeile zwei")
        #expect(item.charCount == 26)

        let target = makePasteboard()
        defer { target.releaseGlobally() }
        let service = PasteService(store: store, pasteboard: target)
        let plain = service.content(for: [item.id], plainText: true)
        #expect(plain.compactMap { $0.data(for: PasteboardTypes.utf8PlainText) } == [Data("Kopf\nZeile eins\nZeile zwei".utf8)])
        #expect(service.content(for: [item.id], plainText: false).count == 3, "a normal paste keeps the three items")
        #expect(SearchEngine(store: store).run(SearchQuery(text: "zwei")).ids == [item.id])
        _ = _dir
    }

    @Test func multiItemCopiesThatShareOnlyTheFirstItemStayApart() async throws {
        let (store, _dir) = try makeStore()
        func texts(_ parts: [String]) -> PasteboardSnapshot {
            PasteboardSnapshot(items: parts.map {
                PasteboardSnapshot.Item(representations: [.init(type: PasteboardTypes.utf8PlainText, data: Data($0.utf8))])
            })
        }
        func images(_ parts: [Data]) -> PasteboardSnapshot {
            PasteboardSnapshot(items: parts.map { PasteboardSnapshot.Item(representations: [.init(type: PasteboardTypes.png, data: $0)]) })
        }
        let a = makePNG(width: 4, height: 4, red: 1, green: 0, blue: 0)
        let b = makePNG(width: 4, height: 4, red: 0, green: 1, blue: 0)
        let c = makePNG(width: 4, height: 4, red: 0, green: 0, blue: 1)
        #expect(try await store.insert(texts(["Kopf", "Zeile eins"])).isNew)
        #expect(try await store.insert(texts(["Kopf", "Zeile zwei"])).isNew)
        #expect(try await store.insert(images([a, b])).isNew)
        let third = try await store.insert(images([a, c]))
        #expect(third.isNew, "image C must not be merged into the copy of A and B")
        #expect(store.snapshot(of: third.item.id)?.items.compactMap { $0.data(for: PasteboardTypes.png) } == [a, c])
        #expect(try await store.insert(images([a, c])).isNew == false, "the same two images again are a re-copy")
        _ = _dir
    }

    @Test func singleItemChecksumsAreUnchanged() {
        // Existing items and imports must still de-duplicate with new copies of the same content.
        let png = makePNG(width: 3, height: 3)
        func digest(_ kind: String, _ body: String) -> String { BlobStore.sha256Hex(Data((kind + "\u{0}" + body).utf8)) }
        #expect(ContentClassifier.classify(textSnapshot("Hallo Welt")).checksum == digest("text", "Hallo Welt"))
        #expect(ContentClassifier.classify(snapshot([(PasteboardTypes.png, png)])).checksum == digest("image", BlobStore.sha256Hex(png)))
    }

    // MARK: Re-copy

    @Test func recopyTakesOverFormattingAndSourceApp() async throws {
        let (store, _dir) = try makeStore()
        var clock = Date(timeIntervalSince1970: 5_000_000)
        store.now = { clock }
        let appA = SourceApp(bundleID: "test.a", name: "AppA")
        let appB = SourceApp(bundleID: "test.b", name: "AppB")
        let first = try await store.insert(textSnapshot("Hallo Welt"), options: InsertOptions(source: appA)).item
        _ = try await store.insert(textSnapshot("Anderes"))

        clock += 60
        let rich = snapshot([(PasteboardTypes.rtf, rtfData("Hallo Welt")), (PasteboardTypes.utf8PlainText, Data("Hallo Welt".utf8))])
        let result = try await store.insert(rich, options: InsertOptions(source: appB))
        #expect(!result.isNew)
        let item = try #require(store.item(first.id))
        #expect(store.items(in: .history).first?.id == first.id)
        #expect(item.isRichText)
        #expect(store.representations(of: item.id).map(\.type) == [PasteboardTypes.rtf, PasteboardTypes.utf8PlainText])
        #expect(item.sourceApp?.name == "AppB")
        #expect(item.updatedAt == clock, "cards reload the rich text")
        #expect(SearchEngine(store: store).run(SearchQuery(text: "AppB")).ids == [item.id])

        clock += 60
        _ = try await store.insert(textSnapshot("Hallo Welt"), options: InsertOptions(source: nil))
        let plain = try #require(store.item(first.id))
        #expect(!plain.isRichText, "the newest copy is plain again")
        #expect(plain.sourceApp?.name == "AppB", "a copy without known app keeps the last app")
        _ = _dir
    }

    @Test func olderImportedOrPinnedCopiesKeepTheirContent() async throws {
        let (store, _dir) = try makeStore()
        var clock = Date(timeIntervalSince1970: 6_000_000)
        store.now = { clock }
        let rich = snapshot([(PasteboardTypes.rtf, rtfData("Notiz")), (PasteboardTypes.utf8PlainText, Data("Notiz".utf8))])
        let item = try await store.insert(rich, options: InsertOptions(source: testSource)).item

        // An older copy (e.g. a Paste import) does not replace newer content.
        _ = try await store.insert(textSnapshot("Notiz"), options: InsertOptions(
            source: SourceApp(bundleID: "test.alt", name: "Alt"), lastCopiedAt: clock - 3_600, importSourceID: "PASTE-1"
        ))
        #expect(store.item(item.id)?.isRichText == true)
        #expect(store.item(item.id)?.sourceApp?.name == testSource.name)

        // A pinned item keeps what was pinned, but still moves to the front of the history.
        let board = try store.createPinboard(name: "Vorlagen", color: .blue)
        try store.pin([item.id], to: board.id)
        _ = try await store.insert(textSnapshot("Anderes"))
        clock += 60
        _ = try await store.insert(textSnapshot("Notiz"), options: InsertOptions(source: SourceApp(bundleID: "test.neu", name: "Neu")))
        let pinned = try #require(store.item(item.id))
        #expect(pinned.isRichText)
        #expect(pinned.sourceApp?.name == testSource.name)
        #expect(store.items(in: .history).first?.id == item.id)
        _ = _dir
    }
}
