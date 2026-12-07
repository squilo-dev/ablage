import AppKit
import Testing
@testable import AblageCore

@Suite("Erfassung und Einfügen", .serialized)
@MainActor
struct CaptureTests {
    /// Writes items with the given types to a pasteboard (like another app would).
    func write(_ items: [[(String, Data)]], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let objects = items.map { reps -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in reps { item.setData(data, forType: NSPasteboard.PasteboardType(type)) }
            return item
        }
        pasteboard.writeObjects(objects)
    }

    /// Reads all types of all items of a pasteboard.
    func contents(of pasteboard: NSPasteboard) -> [[(String, Data)]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            item.types.map { ($0.rawValue, item.data(forType: $0) ?? Data()) }
        }
    }

    func makeMonitor(_ store: ItemStore, _ pasteboard: NSPasteboard, pause: PauseController? = nil) -> ClipboardMonitor {
        let monitor = ClipboardMonitor(pasteboard: pasteboard, store: store, pauseController: pause)
        monitor.sourceAppProvider = { testSource }
        return monitor
    }

    @Test func multiTypeRoundTrip() async throws {
        let (store, _dir) = try makeStore()
        let source = makePasteboard()
        let target = makePasteboard()
        defer { source.releaseGlobally(); target.releaseGlobally() }

        let privateData = Data((0..<30_000).map { UInt8($0 % 233) })
        let original: [[(String, Data)]] = [
            [
                (PasteboardTypes.rtf, rtfData("Hallo Welt")),
                (PasteboardTypes.html, Data("<b>Hallo</b> Welt".utf8)),
                (PasteboardTypes.utf8PlainText, Data("Hallo Welt".utf8)),
                ("com.example.app-private", privateData),
            ],
            [
                (PasteboardTypes.png, makePNG(width: 3, height: 3)),
            ],
        ]
        let monitor = makeMonitor(store, source)
        write(original, to: source)
        // What other apps see on the source pasteboard (includes types the system adds, e.g. UTF-16 text).
        let asRead = contents(of: source)
        await monitor.checkNow()

        let items = store.items(in: .history)
        #expect(items.count == 1, "one copy, one item, even with many types")
        let item = try #require(items.first)
        #expect(item.kind == .text)
        #expect(item.isRichText)
        #expect(item.sourceApp?.bundleID == testSource.bundleID)

        let service = PasteService(store: store, pasteboard: target)
        #expect(service.copy([item.id]))
        let written = contents(of: target)
        #expect(written.count == original.count)
        for index in original.indices {
            // The pasteboard server decides the type order, so compare type → data maps.
            let writtenMap = Dictionary(written[index].filter { $0.0 != PasteboardTypes.marker }, uniquingKeysWith: { a, _ in a })
            let readMap = Dictionary(asRead[index], uniquingKeysWith: { a, _ in a })
            #expect(writtenMap == readMap)
            for (type, data) in original[index] {
                #expect(writtenMap[type] == data, "type \(type) must round-trip unchanged")
            }
        }
        #expect(written[0].contains { $0.0 == PasteboardTypes.marker })
        #expect(target.string(forType: NSPasteboard.PasteboardType(PasteboardTypes.marker)) == item.id.uuidString)

        // Capturing the written pasteboard is an own write: bump only.
        let targetMonitor = makeMonitor(store, target)
        target.clearContents()
        _ = service.copy([item.id])
        await targetMonitor.checkNow()
        #expect(store.count(in: .history) == 1)
        _ = _dir
    }

    @Test func ownWriteMarkerBumpsInsteadOfInserting() async throws {
        let (store, _dir) = try makeStore()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let monitor = makeMonitor(store, pasteboard)
        var clock = Date(timeIntervalSince1970: 3_000_000)
        store.now = { clock }

        write([[(PasteboardTypes.utf8PlainText, Data("erste".utf8))]], to: pasteboard)
        await monitor.checkNow()
        clock += 10
        write([[(PasteboardTypes.utf8PlainText, Data("zweite".utf8))]], to: pasteboard)
        await monitor.checkNow()
        #expect(store.items(in: .history).map(\.text) == ["zweite", "erste"])
        let first = try #require(store.items(in: .history).last)

        clock += 10
        let service = PasteService(store: store, pasteboard: pasteboard)
        _ = service.copy([first.id], plainText: true)
        #expect(pasteboard.types?.map(\.rawValue).contains(PasteboardTypes.utf8PlainText) == true)
        #expect(pasteboard.types?.map(\.rawValue).contains(PasteboardTypes.rtf) == false)
        await monitor.checkNow()
        #expect(store.count(in: .history) == 2)
        #expect(store.items(in: .history).map(\.text) == ["erste", "zweite"])
        #expect(store.item(first.id)?.lastCopiedAt == clock)
        _ = _dir
    }

    @Test func markerOfDeletedItemIsCapturedAsNewCopy() async throws {
        let (store, _dir) = try makeStore()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let monitor = makeMonitor(store, pasteboard)
        write([
            [(PasteboardTypes.utf8PlainText, Data("verwaist".utf8)), (PasteboardTypes.marker, Data(UUID().uuidString.utf8))],
        ], to: pasteboard)
        await monitor.checkNow()
        let item = try #require(store.items(in: .history).first)
        #expect(item.text == "verwaist")
        #expect(!store.representations(of: item.id).contains { $0.type == PasteboardTypes.marker })
        _ = _dir
    }

    @Test func duplicateCopyIsMergedAndAppearsFirst() async throws {
        let (store, _dir) = try makeStore()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let monitor = makeMonitor(store, pasteboard)
        var results: [InsertResult] = []
        monitor.onCapture = { results.append($0) }
        for text in ["a", "b", "a"] {
            write([[(PasteboardTypes.utf8PlainText, Data(text.utf8))]], to: pasteboard)
            await monitor.checkNow()
        }
        #expect(store.items(in: .history).map(\.text) == ["a", "b"])
        #expect(results.map(\.isNew) == [true, true, false])
        _ = _dir
    }

    @Test func pausedMonitorCapturesNothing() async throws {
        let (store, _dir) = try makeStore()
        let pasteboard = makePasteboard()
        let (defaults, defaultsDir) = makeDefaults()
        defer { pasteboard.releaseGlobally(); _ = defaultsDir }
        let pause = PauseController(defaults: defaults)
        let monitor = makeMonitor(store, pasteboard, pause: pause)

        pause.pause(for: .fifteenMinutes)
        write([[(PasteboardTypes.utf8PlainText, Data("geheim".utf8))]], to: pasteboard)
        await monitor.checkNow()
        #expect(store.count(in: .history) == 0)

        pause.resume()
        await monitor.checkNow()
        #expect(store.count(in: .history) == 0, "a copy made while paused is not captured after resuming")

        write([[(PasteboardTypes.utf8PlainText, Data("danach".utf8))]], to: pasteboard)
        await monitor.checkNow()
        #expect(store.items(in: .history).map(\.text) == ["danach"])
        _ = _dir
    }

    @Test func fileCopyFromFinderIsOneFileItem() async throws {
        let (store, _dir) = try makeStore()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let monitor = makeMonitor(store, pasteboard)
        let urls = [URL(fileURLWithPath: "/tmp/Foto.jpg"), URL(fileURLWithPath: "/tmp/Text.txt")]
        pasteboard.clearContents()
        pasteboard.writeObjects(urls as [NSURL])
        await monitor.checkNow()
        let item = try #require(store.items(in: .history).first)
        #expect(item.kind == .file)
        #expect(item.fileURLs.map(\.path) == urls.map(\.path))
        #expect(store.count(in: .history) == 1)
        _ = _dir
    }

    @Test func readerReturnsPartialSnapshotOnSlowProvider() async throws {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let provider = SlowProvider()
        let item = NSPasteboardItem()
        item.setString("schnell", forType: .string)
        item.setDataProvider(provider, forTypes: [NSPasteboard.PasteboardType("com.example.slow")])
        pasteboard.clearContents()
        pasteboard.writeObjects([item])

        let reader = PasteboardReader(timeout: .milliseconds(400))
        let start = Date()
        let outcome = await reader.read(pasteboard)
        #expect(Date().timeIntervalSince(start) < 2.5, "the read must not wait for the slow provider")
        guard case .snapshot(let snap) = outcome else {
            Issue.record("expected a snapshot, got \(outcome)")
            return
        }
        #expect(snap.isPartial)
        #expect(snap.firstData(for: PasteboardTypes.utf8PlainText) == Data("schnell".utf8))
    }

    @Test func readerSkipsOversizedRepresentations() async throws {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        write([[(PasteboardTypes.utf8PlainText, Data("klein".utf8)), ("com.example.big", Data(count: 5_000))]], to: pasteboard)
        let reader = PasteboardReader(maxRepresentationBytes: 1_000)
        guard case .snapshot(let snap) = await reader.read(pasteboard) else {
            Issue.record("expected a snapshot")
            return
        }
        #expect(snap.isPartial)
        #expect(snap.skippedTypes == ["com.example.big"])
        #expect(snap.allTypes == [PasteboardTypes.utf8PlainText])
    }

    @Test func namedPasteboardAccessIsAllowed() {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        #expect(PasteboardAccess.state(of: pasteboard) == .allowed)
        #expect(PasteboardAccessState.allowed.allowsAutomaticCapture)
        #expect(PasteboardAccessState.notDetermined.allowsAutomaticCapture)
        #expect(!PasteboardAccessState.ask.allowsAutomaticCapture)
        #expect(PasteboardAccessState.denied.needsUserAction)
    }

    @Test func appResolverStoresIconAndColour() async throws {
        let (store, _dir) = try makeStore()
        let resolver = AppResolver(store: store)
        let finder = SourceApp(
            bundleID: "com.apple.finder", name: "Finder",
            bundleURL: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        )
        await resolver.ensureInfo(for: finder)
        let info = try #require(store.app("com.apple.finder"))
        #expect(info.name == "Finder")
        let png = try #require(info.iconPNG)
        #expect(ImageProcessing.pixelSize(of: png, type: PasteboardTypes.png) == PixelSize(width: 128, height: 128))
        #expect(info.headerColorHex != nil, "the Finder icon is blue")
        _ = _dir
    }
}

/// Answers data requests only after a long delay.
final class SlowProvider: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        Thread.sleep(forTimeInterval: 3)
        item.setData(Data("langsam".utf8), forType: type)
    }
}
