import AppKit
import Foundation
import ImageIO
import SQLite3
import Testing
@testable import AblageCore

/// A Paste store with one item of every kind and storage variant (see `PasteStoreFixture`).
private struct SampleStore {
    static let pinboardID = "useful_links_5CA8E251-23C8-430B-96D6-EDDDCD2DC7AF"
    static let base = Date(timeIntervalSinceReferenceDate: 818_000_000)

    let directory: URL
    let databaseURL: URL
    let existingFile: URL

    init(in dir: TempDir, extra: [PasteStoreFixture.Item] = []) throws {
        directory = dir.url.appendingPathComponent("paste-store", isDirectory: true)
        existingFile = dir.url.appendingPathComponent("Plan.txt")
        try Data("Plan".utf8).write(to: existingFile)
        databaseURL = try Self.fixture(existingFile: existingFile, extra: extra).write(to: directory)
    }

    static func text(_ string: String) -> PasteStoreFixture.Representation {
        .init(PasteboardTypes.utf8PlainText, Data(string.utf8))
    }

    static func fixture(existingFile: URL, extra: [PasteStoreFixture.Item]) -> PasteStoreFixture {
        typealias Item = PasteStoreFixture.Item
        func at(_ minutes: Double) -> Date { base.addingTimeInterval(minutes * 60) }
        let items: [Item] = [
            Item(identifier: "t-rich", rawType: 5, createdAt: at(-60), timestamp: at(-1), app: "com.apple.Notes",
                 pasteboardItems: [[.init(PasteboardTypes.rtf, rtfData("Fett gedruckt")), text("Fett gedruckt")]]),
            Item(identifier: "t-lzvn", rawType: 5, createdAt: at(-50), timestamp: at(-50), app: "com.apple.Notes",
                 pasteboardItems: [[text(String(repeating: "Kleiner Text mit Länge ", count: 20))]], storage: .lzvn),
            Item(identifier: "l-link", rawType: 4, createdAt: at(-40), timestamp: at(-40), app: "com.apple.Safari",
                 pasteboardItems: [[text("https://example.com/seite")]], storage: .compressed,
                 preview: .init(url: "https://example.com/seite", urlName: "Beispielseite",
                                urlIconData: makePNG(width: 32, height: 32, red: 0, green: 0, blue: 1))),
            Item(identifier: "l-bare", rawType: 4, createdAt: at(-35), timestamp: at(-35), app: "com.apple.Safari",
                 pasteboardItems: [[text("example.org/pfad")]], preview: .init(url: "http://example.org/pfad")),
            Item(identifier: "i-image", rawType: 1, createdAt: at(-30), timestamp: at(-30), app: "com.apple.Preview",
                 pasteboardItems: [[.init(PasteboardTypes.png, makePNG(width: 40, height: 30)), text("Folientext"),
                                    .init("com.microsoft.Art--GVML-ClipFormat", Data([1, 2, 3]))]],
                 storage: .external, preview: .init(imageSize: [40, 30])),
            Item(identifier: "f-gone", rawType: 3, createdAt: at(-25), timestamp: at(-25), app: "com.apple.finder",
                 pasteboardItems: [[.init(PasteboardTypes.fileURL, Data("file:///.file/id=4242.4242".utf8)),
                                    text("Bericht.pdf")]],
                 preview: .init(filePaths: ["/Users/test/Bericht.pdf"])),
            Item(identifier: "f-real", rawType: 3, createdAt: at(-20), timestamp: at(-20), app: "com.apple.finder",
                 pasteboardItems: [[.init(PasteboardTypes.fileURL, Data(existingFile.absoluteString.utf8))],
                                   [.init(PasteboardTypes.fileURL, Data(existingFile.absoluteString.utf8)), text("Plan.txt")]],
                 preview: .init(filePaths: [existingFile.path])),
            Item(identifier: "p-both", rawType: 5, createdAt: at(-500), timestamp: at(-10), pinboard: pinboardID,
                 displayOrder: 1, app: "com.apple.Notes", pasteboardItems: [[text("Angeheftet und im Verlauf")]]),
            Item(identifier: "p-only", rawType: 5, title: "Vorlage", createdAt: at(-600), timestamp: nil,
                 pinboard: pinboardID, displayOrder: 0, app: "com.apple.Notes",
                 pasteboardItems: [[text("Nur angeheftet"), .init("org.nspasteboard.source", Data("com.apple.Notes".utf8)),
                                    .init(PasteStoreFormat.ownMarkerType, Data())]]),
            Item(identifier: "x-marker", rawType: 5, createdAt: at(-5), timestamp: at(-5),
                 pasteboardItems: [[.init(PasteStoreFormat.ownMarkerType, Data())]]),
            Item(identifier: "x-missing", rawType: 1, createdAt: at(-4), timestamp: at(-4),
                 pasteboardItems: [[.init(PasteboardTypes.png, makePNG(width: 8, height: 8))]], storage: .missingExternal),
            Item(identifier: "t-dup", rawType: 5, createdAt: at(-3), timestamp: at(-3), app: "com.apple.Notes",
                 pasteboardItems: [[.init(PasteboardTypes.rtf, rtfData(String(repeating: "Kleiner Text mit Länge ", count: 20))),
                                    text(String(repeating: "Kleiner Text mit Länge ", count: 20))]]),
        ]
        return PasteStoreFixture(
            apps: [
                .init(bundleID: "com.apple.Notes", name: "Notizen", iconPNG: makePNG(width: 256, height: 256, red: 1, green: 0.8, blue: 0)),
                .init(bundleID: "com.apple.Safari", name: "\u{200E}Safari", iconPNG: makePNG(width: 256, height: 256, red: 0, green: 0.5, blue: 1),
                      rawColor: 0xFF62_A9F5),
                .init(bundleID: "com.apple.Preview", name: "Vor\u{AD}schau", rawColor: 0xFF00_C7F7),
                .init(bundleID: "com.apple.finder", name: "Finder", iconPNG: makePNG(width: 256, height: 256), rawColor: 0xFF62_A9F5),
                .init(bundleID: "com.example.unused", name: "Unbenutzt"),
            ],
            pinboards: [.init(identifier: pinboardID, name: "Nützliche Links", colorCode: 0xF0_554D, index: 1)],
            items: items + extra
        )
    }
}

@Suite("PasteImport")
@MainActor
struct PasteImportTests {
    // MARK: Full import

    @Test func importsEveryKindWithMetadata() async throws {
        let (store, dir) = try makeStore()
        let sample = try SampleStore(in: dir)
        var progress: [Int] = []
        let importer = PasteImporter(temporaryDirectory: dir.url) { done, _ in progress.append(done) }
        let report = try await importer.importStore(at: sample.databaseURL, into: store, dryRun: false)

        #expect(report.errors.isEmpty)
        #expect(report.importedByKind == [.text: 4, .link: 2, .image: 1, .file: 2])
        #expect(report.merged == 1)
        #expect(report.skipped == ["leerer Inhalt": 1, "externe Datei fehlt": 1])
        #expect(report.kindChanges.isEmpty)
        #expect(report.sourceItems == 12)
        #expect(report.sourceInHistory == 11)
        #expect(report.sourceByKind == [.text: 6, .link: 2, .image: 2, .file: 2])
        #expect(report.sourcePinboards == [.init(name: "Nützliche Links", count: 2)])
        #expect(report.pinboardsCreated == 1)
        #expect(report.appsAdded == 4)
        #expect(progress == Array(1...12))

        func item(_ id: String) throws -> ClipItem { try #require(store.item(importSourceID: id)) }

        let rich = try item("t-rich")
        #expect(rich.kind == .text && rich.isRichText)
        #expect(rich.createdAt == SampleStore.base.addingTimeInterval(-3600))
        #expect(rich.lastCopiedAt == SampleStore.base.addingTimeInterval(-60))
        #expect(rich.sourceApp?.bundleID == "com.apple.Notes")
        #expect(rich.sourceApp?.name == "Notizen")
        #expect(rich.inHistory && !rich.isPinned)
        #expect(store.snapshot(of: rich.id)?.items.first?.types == [PasteboardTypes.rtf, PasteboardTypes.utf8PlainText])

        #expect(try item("t-lzvn").text.hasPrefix("Kleiner Text"))

        let link = try item("l-link")
        #expect(link.kind == .link)
        #expect(link.url?.absoluteString == "https://example.com/seite")
        #expect(link.linkTitle == "Beispielseite")
        #expect(link.linkIconRef != nil)
        #expect(link.linkFetchedAt != nil)

        let bare = try item("l-bare")
        #expect(bare.kind == .link)
        #expect(bare.url?.absoluteString == "http://example.org/pfad")
        #expect(bare.linkFetchedAt == nil)

        let image = try item("i-image")
        #expect(image.kind == .image)
        #expect(image.imageSize == PixelSize(width: 40, height: 30))
        #expect(image.thumbnailRef != nil)
        #expect(store.snapshot(of: image.id)?.allTypes
            == [PasteboardTypes.png, PasteboardTypes.utf8PlainText, "com.microsoft.Art--GVML-ClipFormat"])

        let gone = try item("f-gone")
        #expect(gone.kind == .file)
        #expect(gone.fileURLs.map(\.path) == ["/Users/test/Bericht.pdf"])
        #expect(store.snapshot(of: gone.id)?.firstData(for: PasteboardTypes.fileURL)
            == Data("file:///.file/id=4242.4242".utf8))

        let real = try item("f-real")
        #expect(real.kind == .file)
        #expect(real.fileURLs.count == 2)
        #expect(store.snapshot(of: real.id)?.items.count == 2)

        let board = try #require(store.pinboards.first)
        #expect(board.name == "Nützliche Links")
        #expect(board.color == .red)
        #expect(board.importSourceID == SampleStore.pinboardID)
        let pinnedOnly = try item("p-only")
        #expect(!pinnedOnly.inHistory && pinnedOnly.pinboardID == board.id)
        #expect(pinnedOnly.title == "Vorlage")
        #expect(pinnedOnly.lastCopiedAt == SampleStore.base.addingTimeInterval(-600 * 60))
        let both = try item("p-both")
        #expect(both.inHistory && both.pinboardID == board.id)
        #expect(store.itemIDs(in: .pinboard(board.id)) == [pinnedOnly.id, both.id])
        #expect(store.snapshot(of: pinnedOnly.id)?.allTypes == [PasteboardTypes.utf8PlainText, "org.nspasteboard.source"])

        #expect(store.count(in: .history) == 8)
        #expect(store.item(importSourceID: "t-dup") == nil)
        #expect(store.item(importSourceID: "x-marker") == nil)
    }

    @Test func appsGetPasteIconAndColour() async throws {
        let (store, dir) = try makeStore()
        let sample = try SampleStore(in: dir)
        _ = try await PasteImporter(temporaryDirectory: dir.url).importStore(at: sample.databaseURL, into: store, dryRun: false)

        let safari = try #require(store.app("com.apple.Safari"))
        #expect(safari.name == "Safari")
        #expect(safari.headerColorHex == "#62A9F5")
        let icon = try #require(safari.iconPNG)
        let source = try #require(CGImageSourceCreateWithData(icon as CFData, nil))
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        #expect(props?[kCGImagePropertyPixelWidth] as? Int == AppResolver.iconPixelSize)

        #expect(store.app("com.apple.Notes")?.headerColorHex == nil)   // Paste's grey = neutral
        #expect(store.app("com.apple.Preview")?.name == "Vorschau")
        #expect(store.app("com.apple.Preview")?.iconPNG == nil)
        #expect(store.app("com.example.unused") == nil)
    }

    @Test func keepsAppsAblageAlreadyKnows() async throws {
        let (store, dir) = try makeStore()
        let sample = try SampleStore(in: dir)
        let own = AppInfo(bundleID: "com.apple.Safari", name: "Safari", iconPNG: makePNG(width: 128, height: 128), headerColorHex: "#112233")
        try store.upsertApp(own)
        let report = try await PasteImporter(temporaryDirectory: dir.url).importStore(at: sample.databaseURL, into: store, dryRun: false)
        #expect(report.appsAdded == 3)
        #expect(store.app("com.apple.Safari")?.headerColorHex == "#112233")
    }

    // MARK: Idempotency and dry run

    @Test func secondRunAddsNothing() async throws {
        let (store, dir) = try makeStore()
        let sample = try SampleStore(in: dir)
        let importer = PasteImporter(temporaryDirectory: dir.url)
        _ = try await importer.importStore(at: sample.databaseURL, into: store, dryRun: false)
        let ids = Set(store.itemIDs(in: .history) + store.itemIDs(in: .pinboard(store.pinboards[0].id)))
        let order = store.itemIDs(in: .pinboard(store.pinboards[0].id))

        let again = try await importer.importStore(at: sample.directory, into: store, dryRun: false)
        #expect(again.importedCount == 0)
        #expect(again.merged == 0)
        #expect(again.alreadyImported == 10)
        #expect(again.pinboardsCreated == 0 && again.pinboardsExisting == 1)
        #expect(again.appsAdded == 0)
        #expect(store.pinboards.count == 1)
        #expect(Set(store.itemIDs(in: .history) + store.itemIDs(in: .pinboard(store.pinboards[0].id))) == ids)
        #expect(store.itemIDs(in: .pinboard(store.pinboards[0].id)) == order)

        let dry = try await importer.importStore(at: sample.databaseURL, into: store, dryRun: true)
        #expect(dry.importedCount == 0 && dry.merged == 0 && dry.alreadyImported == 10)
    }

    @Test func dryRunWritesNothingAndPredictsTheRealRun() async throws {
        let (store, dir) = try makeStore()
        let sample = try SampleStore(in: dir)
        let importer = PasteImporter(temporaryDirectory: dir.url)
        let dry = try await importer.importStore(at: sample.databaseURL, into: store, dryRun: true)
        #expect(dry.dryRun)
        #expect(await store.stats().itemCount == 0)
        #expect(store.pinboards.isEmpty)
        #expect(store.apps().isEmpty)
        #expect(BlobStore(directory: store.location.blobsDirectory).totalSize() == 0)
        #expect(dry.summaryLines.first == "Probelauf, nichts gespeichert.")

        let real = try await importer.importStore(at: sample.databaseURL, into: store, dryRun: false)
        #expect(dry.importedByKind == real.importedByKind)
        #expect(dry.merged == real.merged)
        #expect(dry.skipped == real.skipped)
        #expect(dry.pinboardsCreated == real.pinboardsCreated)
        #expect(dry.appsAdded == real.appsAdded)
    }

    @Test func mergesWithItemsAlreadyInAblage() async throws {
        let (store, dir) = try makeStore()
        let sample = try SampleStore(in: dir)
        let existing = try await store.insert(textSnapshot(String(repeating: "Kleiner Text mit Länge ", count: 20))).item
        let importer = PasteImporter(temporaryDirectory: dir.url)
        let report = try await importer.importStore(at: sample.databaseURL, into: store, dryRun: false)
        #expect(report.merged == 2)
        #expect(report.importedByKind[.text] == 3)
        #expect(store.item(existing.id)?.importSourceID == "t-lzvn")
        #expect(store.item(existing.id)?.lastCopiedAt == existing.lastCopiedAt)

        let again = try await importer.importStore(at: sample.databaseURL, into: store, dryRun: false)
        #expect(again.merged == 0 && again.alreadyImported == 10)
    }

    @Test func usesAnExistingPinboardWithTheSameName() async throws {
        let (store, dir) = try makeStore()
        let sample = try SampleStore(in: dir)
        let own = try store.createPinboard(name: "nützliche links", color: .green)
        let report = try await PasteImporter(temporaryDirectory: dir.url).importStore(at: sample.databaseURL, into: store, dryRun: false)
        #expect(report.pinboardsCreated == 0 && report.pinboardsExisting == 1)
        #expect(store.pinboards.count == 1)
        #expect(store.pinboards[0].importSourceID == SampleStore.pinboardID)
        #expect(store.pinboards[0].color == .green)
        #expect(store.count(in: .pinboard(own.id)) == 2)
    }

    // MARK: Source safety and formats

    @Test func neverChangesTheSourceStore() async throws {
        let (store, dir) = try makeStore()
        let sample = try SampleStore(in: dir)
        func listing() throws -> [String: String] {
            var result: [String: String] = [:]
            let enumerator = FileManager.default.enumerator(at: sample.directory, includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                var isDirectory: ObjCBool = false
                FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                if !isDirectory.boolValue { result[url.lastPathComponent] = BlobStore.sha256Hex(try Data(contentsOf: url)) }
            }
            return result
        }
        let before = try listing()
        _ = try await PasteImporter(temporaryDirectory: dir.url).importStore(at: sample.databaseURL, into: store, dryRun: false)
        #expect(try listing() == before)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.url.path)
            .filter { $0.hasPrefix("ablage-paste-import-") }
        #expect(leftovers.isEmpty)
    }

    @Test func readsChangesThatAreStillInTheWAL() async throws {
        let (store, dir) = try makeStore()
        let sample = try SampleStore(in: dir)
        var writer: OpaquePointer?
        #expect(sqlite3_open(sample.databaseURL.path, &writer) == SQLITE_OK)
        defer { sqlite3_close(writer) }
        #expect(sqlite3_exec(writer, "PRAGMA wal_autocheckpoint = 0; UPDATE ZITEMENTITY SET ZTITLE = 'Neu' WHERE ZIDENTIFIER = 't-rich'", nil, nil, nil) == SQLITE_OK)
        #expect(FileManager.default.fileExists(atPath: sample.databaseURL.path + "-wal"))

        _ = try await PasteImporter(temporaryDirectory: dir.url).importStore(at: sample.databaseURL, into: store, dryRun: false)
        #expect(store.item(importSourceID: "t-rich")?.title == "Neu")
    }

    @Test func rejectsMissingAndForeignFiles() async throws {
        let (store, dir) = try makeStore()
        let importer = PasteImporter(temporaryDirectory: dir.url)
        await #expect(throws: PasteImportError.self) {
            _ = try await importer.importStore(at: dir.url.appendingPathComponent("fehlt.sqlite"), into: store, dryRun: true)
        }
        let foreign = dir.url.appendingPathComponent("anders.sqlite")
        var db: OpaquePointer?
        sqlite3_open(foreign.path, &db)
        sqlite3_exec(db, "CREATE TABLE notes (id INTEGER)", nil, nil, nil)
        sqlite3_close(db)
        do {
            _ = try await importer.importStore(at: foreign, into: store, dryRun: true)
            Issue.record("expected unsupportedFormat")
        } catch let error as PasteImportError {
            guard case .unsupportedFormat = error else {
                Issue.record("unexpected \(error)")
                return
            }
        }
    }

    @Test func reportShowsCountsButNoContent() async throws {
        let (store, dir) = try makeStore()
        let sample = try SampleStore(in: dir)
        let report = try await PasteImporter(temporaryDirectory: dir.url).importStore(at: sample.databaseURL, into: store, dryRun: false)
        let text = report.summaryLines.joined(separator: "\n")
        #expect(text.contains("In Paste: 12 Einträge, davon 11 im Verlauf, 2 in „Nützliche Links“"))
        #expect(text.contains("Importiert: 9"))
        #expect(text.contains("Übersprungen: 2"))
        for secret in ["Fett gedruckt", "Kleiner Text", "example.com", "Bericht", "Vorlage", "Folientext"] {
            #expect(!text.contains(secret))
        }
    }
}

@Suite("PasteFormat")
struct PasteFormatTests {
    @Test func unwrapsCoreDataExternalStorage() throws {
        let plist = Data("bplist00".utf8)
        #expect(try PastePayloadDecoder.unwrap(Data([0x01]) + plist) { _ in nil } == plist)
        #expect(try PastePayloadDecoder.unwrap(plist) { _ in nil } == plist)
        let reference = Data([0x02]) + Data("427F5E92-45D7-4BDB-8241-402D98E51D0D".utf8) + Data([0])
        #expect(try PastePayloadDecoder.unwrap(reference) { name in
            name == "427F5E92-45D7-4BDB-8241-402D98E51D0D" ? plist : nil
        } == plist)
        #expect(throws: PastePayloadError.missingExternalFile("427F5E92-45D7-4BDB-8241-402D98E51D0D")) {
            try PastePayloadDecoder.unwrap(reference) { _ in nil }
        }
        let escaping = Data([0x02]) + Data("../../etc/passwd".utf8) + Data([0])
        #expect(throws: PastePayloadError.self) { try PastePayloadDecoder.unwrap(escaping) { _ in plist } }
        #expect(throws: PastePayloadError.missingData) { try PastePayloadDecoder.unwrap(Data()) { _ in nil } }
    }

    @Test func decompressesBothContainerVariants() throws {
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["types": ["a"], "padding": String(repeating: "x", count: 900)], format: .binary, options: 0
        )
        let lzfse = try (plist as NSData).compressed(using: .lzfse) as Data
        #expect(lzfse.starts(with: Data("bvx".utf8)))
        #expect(try PastePayloadDecoder.decompressIfNeeded(lzfse) == plist)
        let lzvn = PasteStoreFixture.lzvnLiteralContainer(plist)
        #expect(lzvn.starts(with: Data("bvxn".utf8)))
        #expect(try PastePayloadDecoder.decompressIfNeeded(lzvn) == plist)
        #expect(try PastePayloadDecoder.decompressIfNeeded(plist) == plist)
        #expect(throws: PastePayloadError.self) { try PastePayloadDecoder.decompressIfNeeded(Data("bvx2kaputt".utf8)) }
    }

    @Test func pasteboardListKeepsOrderAndDropsPasteMarker() throws {
        struct Entry: Encodable {
            var types: [String]
            var dataByType: [String: Data]
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode([
            Entry(types: ["b", "a", "lazy", PasteStoreFormat.ownMarkerType],
                  dataByType: ["a": Data([1]), "b": Data([2]), "z": Data([3]), PasteStoreFormat.ownMarkerType: Data()]),
            Entry(types: [PasteStoreFormat.ownMarkerType], dataByType: [PasteStoreFormat.ownMarkerType: Data()]),
        ])
        let (snapshot, missing) = try PastePayloadDecoder.snapshot(fromPlist: data)
        #expect(snapshot.items.count == 1)
        #expect(snapshot.items[0].types == ["b", "a", "z"])
        #expect(missing == 1)
        #expect(throws: PastePayloadError.self) { try PastePayloadDecoder.snapshot(fromPlist: Data("kein plist".utf8)) }
    }

    @Test func previewIsReadLeniently() throws {
        let dict: [String: Any] = [
            "type": "link", "url": ["relative": "https://example.com"], "urlName": "Seite",
            "urlIconData": Data([1, 2]), "text": ["run", ["NSFont": Data()]], "imageSize": "kaputt",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
        let preview = try #require(PastePayloadDecoder.preview(from: data))
        #expect(preview.type == "link")
        #expect(preview.url == "https://example.com")
        #expect(preview.urlName == "Seite")
        #expect(preview.urlIconData == Data([1, 2]))
        #expect(preview.imageSize == nil)
        #expect(PastePayloadDecoder.preview(from: Data("x".utf8)) == nil)

        let files = PastePreview(filePaths: ["/Users/a/b.pdf", "file:///Users/a/c.txt", "relativ"])
        #expect(files.fileURLs.map(\.path) == ["/Users/a/b.pdf", "/Users/a/c.txt"])
    }

    @Test func typesColoursAndNames() {
        #expect(PasteItemType(rawType: 1) == .image)
        #expect(PasteItemType(rawType: 3) == .file)
        #expect(PasteItemType(rawType: 4) == .link)
        #expect(PasteItemType(rawType: 5) == .text)
        #expect(PasteItemType(rawType: 9) == .unknown)
        #expect(PasteItemType(rawType: 5, previewType: "files") == .file)
        #expect(PasteItemType(rawType: 7, previewType: nil).itemKind == nil)

        #expect(PasteStoreFormat.headerColorHex(rawColor: 4_294_490_414) == "#F8B92E")
        #expect(PasteStoreFormat.headerColorHex(rawColor: 0xFF00_0000) == "#000000")
        #expect(PasteStoreFormat.headerColorHex(rawColor: 0xFF7F_7F7F) == nil)
        #expect(PasteStoreFormat.headerColorHex(rawColor: 0x0012_3456) == nil)
        #expect(PasteStoreFormat.headerColorHex(rawColor: nil) == nil)
        #expect(PasteStoreFormat.hex(colorCode: 15_750_477) == "#F0554D")
        #expect(PasteStoreFormat.pinboardColor(colorCode: 15_750_477) == .red)
        let pasteColours: [(Int, PinboardColor)] = [
            (0xF0_554D, .red), (0xFA_9214, .orange), (0xFA_B700, .yellow), (0x52_CC64, .green),
            (0x62_A9F5, .blue), (0xB6_63E0, .purple), (0xFA_506F, .pink), (0x8F_8F93, .gray),
        ]
        for (code, colour) in pasteColours {
            #expect(PasteStoreFormat.pinboardColor(colorCode: code) == colour)
        }
        // Unknown codes: nearest palette colour.
        #expect(PasteStoreFormat.pinboardColor(colorCode: 0x30_B0C7) == .teal)

        #expect(PasteStoreFormat.cleanAppName("System\u{AD}informationen") == "Systeminformationen")
        #expect(PasteStoreFormat.cleanAppName("\u{200E}WhatsApp ") == "WhatsApp")
        #expect(PasteStoreFormat.date(0) == Date(timeIntervalSince1970: 978_307_200))
    }
}
