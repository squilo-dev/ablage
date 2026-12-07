import Foundation
import Testing
@testable import AblageCore

@Suite("Suche")
@MainActor
struct SearchTests {
    @Test func matchExpression() {
        #expect(SearchEngine.matchExpression(for: "meeting folien") == "\"meeting\"* \"folien\"*")
        #expect(SearchEngine.matchExpression(for: "  ") == nil)
        #expect(SearchEngine.matchExpression(for: "\"*\" -") == nil)
        #expect(SearchEngine.matchExpression(for: "say \"hi\"") == "\"say\"* \"hi\"*")
    }

    @Test func prefixDiacriticsAndFields() async throws {
        let (store, _dir) = try makeStore()
        let engine = SearchEngine(store: store)
        let mueller = try await store.insert(textSnapshot("Herr Müller aus der Hauptstraße"), options: InsertOptions(source: SourceApp(bundleID: "com.apple.mail", name: "Mail"))).item
        let link = try await store.insert(textSnapshot("https://example.com/rechnung")).item
        let file = try await store.insert(SnapshotBuilder.files([URL(fileURLWithPath: "/tmp/Angebot_Kunde.pdf")])).item
        let image = try await store.insert(snapshot([(PasteboardTypes.png, makePNG(width: 4, height: 4))])).item
        try store.setOCRText("Quittung Café", for: image.id)

        #expect(engine.search(SearchQuery(text: "muller")).map(\.id) == [mueller.id])
        #expect(engine.search(SearchQuery(text: "haupt")).map(\.id) == [mueller.id])
        #expect(engine.search(SearchQuery(text: "MÜLL haupt")).map(\.id) == [mueller.id])
        #expect(engine.search(SearchQuery(text: "müller nichtda")).isEmpty)
        #expect(engine.search(SearchQuery(text: "mail")).map(\.id) == [mueller.id], "app name is searchable")
        #expect(engine.search(SearchQuery(text: "rechn")).map(\.id) == [link.id])
        #expect(engine.search(SearchQuery(text: "angebot")).map(\.id) == [file.id])
        #expect(engine.search(SearchQuery(text: "cafe")).map(\.id) == [image.id], "OCR text is searchable")
        #expect(engine.count(SearchQuery(text: "a")) == 2, "aus (Text) and Angebot (Datei)")

        try store.setTitle("Wichtige Notiz", for: link.id)
        #expect(engine.search(SearchQuery(text: "wichtig")).map(\.id) == [link.id])
        try store.delete([link.id], from: nil)
        #expect(engine.search(SearchQuery(text: "wichtig")).isEmpty)
        _ = _dir
    }

    @Test func filtersAndOrder() async throws {
        let (store, _dir) = try makeStore()
        var clock = Date(timeIntervalSince1970: 2_000_000)
        store.now = { clock }
        let engine = SearchEngine(store: store)
        let board = try store.createPinboard(name: "Projekt", color: .blue)
        let safari = SourceApp(bundleID: "com.apple.Safari", name: "Safari")
        let a = try await store.insert(textSnapshot("Projekt Alpha"), options: InsertOptions(source: safari)).item
        clock += 100
        let b = try await store.insert(textSnapshot("https://alpha.example.com"), options: InsertOptions(source: safari)).item
        clock += 100
        let c = try await store.insert(textSnapshot("Alpha intern"), options: InsertOptions(inHistory: false, pinboardID: board.id)).item

        #expect(engine.search(SearchQuery(text: "alpha")).map(\.id) == [c.id, b.id, a.id], "newest first, pinboards included")
        #expect(engine.search(SearchQuery(text: "alpha", kinds: [.link])).map(\.id) == [b.id])
        #expect(engine.search(SearchQuery(text: "alpha", appBundleIDs: ["com.apple.Safari"])).map(\.id) == [b.id, a.id])
        #expect(engine.search(SearchQuery(pinboardIDs: [board.id])).map(\.id) == [c.id])
        let range = Date(timeIntervalSince1970: 2_000_050)..<Date(timeIntervalSince1970: 2_000_150)
        #expect(engine.search(SearchQuery(dateRange: range)).map(\.id) == [b.id])
        #expect(engine.search(SearchQuery()).count == 3)
        #expect(engine.search(SearchQuery(text: "alpha"), offset: 1, limit: 1).map(\.id) == [b.id])
        _ = _dir
    }
}
