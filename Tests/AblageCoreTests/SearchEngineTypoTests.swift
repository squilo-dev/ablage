import AppKit
import Foundation
import Testing
@testable import AblageCore

@Suite("Suche: Tippfehler, Filter, Leistung")
@MainActor
struct SearchEngineTypoTests {
    @Test func typoTolerance() async throws {
        let (store, _dir) = try makeStore()
        let engine = SearchEngine(store: store)
        let meeting = try await store.insert(textSnapshot("Meeting mit dem Lieferanten am Donnerstag")).item
        let invoice = try await store.insert(textSnapshot("Rechnungsnummer 2026-117 für die Wartung")).item
        _ = try await store.insert(textSnapshot("Ganz anderer Inhalt ohne Bezug")).item

        let exact = engine.run(SearchQuery(text: "meeting"))
        #expect(exact.ids == [meeting.id])
        #expect(!exact.isApproximate)

        let swapped = engine.run(SearchQuery(text: "meetnig"))
        #expect(swapped.ids == [meeting.id], "two neighbours swapped")
        #expect(swapped.isApproximate)
        #expect(swapped.highlightTerms.contains("meeting"))

        #expect(engine.ids(SearchQuery(text: "lieferantn")) == [meeting.id], "one letter missing")
        #expect(engine.ids(SearchQuery(text: "donerstag")) == [meeting.id])
        #expect(engine.ids(SearchQuery(text: "rechnug")) == [invoice.id], "typo in the start of a longer word")
        #expect(engine.ids(SearchQuery(text: "meetnig donerstag")) == [meeting.id], "every word widened")
        #expect(engine.ids(SearchQuery(text: "wartnug lieferant")).isEmpty, "all words must still match one item")
        #expect(engine.ids(SearchQuery(text: "mit")) == [meeting.id])
        #expect(engine.ids(SearchQuery(text: "mxt")).isEmpty, "short words get no typo tolerance")
        #expect(engine.ids(SearchQuery(text: "qwertzuiop")).isEmpty)
        #expect(engine.ids(SearchQuery(text: "meetnig", kinds: [.link])).isEmpty, "filters still apply")

        // The vocabulary follows store changes.
        let later = try await store.insert(textSnapshot("Quittung Baumarkt")).item
        #expect(engine.ids(SearchQuery(text: "quittnug")) == [later.id])
        _ = _dir
    }

    @Test func distanceMatcher() {
        func distance(_ query: String, _ term: String, whole: Int = 1, prefix: Int = 0) -> Int? {
            var matcher = DistanceMatcher(query: query.unicodeScalars.map(\.value))
            return matcher.distance(to: term.unicodeScalars.map(\.value), wholeLimit: whole, prefixLimit: prefix)
        }
        #expect(distance("meeting", "meeting") == 0)
        #expect(distance("meetnig", "meeting") == 1)
        #expect(distance("metting", "meeting") == 1)
        #expect(distance("meetig", "meeting") == 1)
        #expect(distance("meetingg", "meeting") == 1)
        #expect(distance("meating", "meeting") == 1)
        #expect(distance("mtieeng", "meeting") == nil)
        #expect(distance("rechnug", "rechnungsnummer", whole: 2, prefix: 1) == 1)
        #expect(distance("rechnug", "rechnungsnummer", whole: 2, prefix: 0) == nil)
        #expect(distance("haus", "maus") == 1)
        #expect(distance("haus", "hausboot") == nil)
    }

    @Test func filtersCombine() async throws {
        let (store, _dir) = try makeStore()
        let engine = SearchEngine(store: store)
        let a = try store.createPinboard(name: "A", color: .red)
        let b = try store.createPinboard(name: "B", color: .blue)
        let link = try await store.insert(textSnapshot("https://example.com/projekt"), options: InsertOptions(pinboardID: a.id)).item
        let image = try await store.insert(snapshot([(PasteboardTypes.png, makePNG(width: 3, height: 3))]),
                                           options: InsertOptions(pinboardID: b.id)).item
        let text = try await store.insert(textSnapshot("Projekt Notiz")).item
        try store.setOCRText("Projekt Folie", for: image.id)

        #expect(engine.ids(SearchQuery(text: "projekt")) == [text.id, image.id, link.id])
        #expect(engine.ids(SearchQuery(text: "projekt", kinds: [.link, .image])) == [image.id, link.id], "types OR")
        #expect(engine.ids(SearchQuery(pinboardIDs: [a.id, b.id])) == [image.id, link.id], "pinboards OR")
        #expect(engine.ids(SearchQuery(kinds: [.text], pinboardIDs: [a.id])).isEmpty, "categories AND")
        #expect(engine.ids(SearchQuery(text: "folie")) == [image.id], "OCR text")
        _ = _dir
    }

    @Test func filterAppsUseAppNames() async throws {
        let (store, _dir) = try makeStore()
        let engine = SearchEngine(store: store)
        _ = try await store.insert(textSnapshot("x"), options: InsertOptions(source: SourceApp(bundleID: "com.b", name: "Beta")))
        _ = try await store.insert(textSnapshot("y"), options: InsertOptions(source: SourceApp(bundleID: "com.a", name: "alt")))
        try store.upsertApp(AppInfo(bundleID: "com.a", name: "Alpha"))
        try store.upsertApp(AppInfo(bundleID: "com.unused", name: "Ohne Einträge"))
        #expect(engine.filterApps().map(\.name) == ["Alpha", "Beta"])
        _ = _dir
    }

    /// SPEC: results in under 100 ms with 10 000 items (debug build, cold and warm vocabulary).
    @Test func performanceWith10000Items() async throws {
        let (store, _dir) = try makeStore()
        let engine = SearchEngine(store: store)
        let board = try store.createPinboard(name: "Projekt", color: .green)
        try fill(store, count: 10_000, pinboard: board.id)
        #expect(store.count(in: .history) + store.count(in: .pinboard(board.id)) >= 10_000)

        let now = Date()
        let queries: [(String, SearchQuery)] = [
            ("one prefix", SearchQuery(text: "proj")),
            ("two words", SearchQuery(text: "angebot liefer")),
            ("three words + filters", SearchQuery(text: "rechnung mai 2026", kinds: [.text], appBundleIDs: ["com.apple.mail"])),
            ("pinboard + date", SearchQuery(pinboardIDs: [board.id], dateRange: DateFilter.thisMonth.range(now: now))),
            ("type only (many ids)", SearchQuery(kinds: [.text])),
            ("typo, cold vocabulary", SearchQuery(text: "lieferschien")),
            ("typo, other letters", SearchQuery(text: "zusammenfasung prsentation")),
            ("typo, warm vocabulary", SearchQuery(text: "angebto")),
            ("nothing", SearchQuery(text: "xqzvw")),
        ]
        let clock = ContinuousClock()
        for (name, query) in queries {
            var result = SearchResult()
            let elapsed = clock.measure { result = engine.run(query) }
            print("search \(name): \(elapsed) → \(result.ids.count) ids\(result.isApproximate ? " (typo)" : "")")
            #expect(elapsed < TestTiming.limit(.milliseconds(100)), "\(name) took \(elapsed)")
        }
        #expect(!engine.run(SearchQuery(text: "lieferschien")).ids.isEmpty, "typo fallback finds 'lieferschein'")
        _ = _dir
    }

    /// 10 000 items with German words, numbers, codes and URLs; varied apps, kinds and dates.
    private func fill(_ store: ItemStore, count: Int, pinboard: PinboardID) throws {
        var random = SplitMix64(seed: 42)
        let words = Self.words
        let apps = [("com.apple.mail", "Mail"), ("com.apple.Safari", "Safari"), ("com.google.Chrome", "Google Chrome"),
                    ("com.apple.Notes", "Notizen"), ("com.apple.Terminal", "Terminal"), ("com.microsoft.Word", "Microsoft Word"),
                    ("com.tinyspeck.slackmacgap", "Slack"), ("com.apple.finder", "Finder")]
        let start = Date().addingTimeInterval(-90 * 86_400)
        try store.db.transaction {
            for index in 0..<count {
                let length = 4 + Int(random.next() % 40)
                var parts: [String] = []
                for _ in 0..<length {
                    switch random.next() % 10 {
                    case 0: parts.append(String(random.next() % 100_000))
                    case 1: parts.append(Self.code(&random))
                    default: parts.append(words[Int(random.next() % UInt64(words.count))])
                    }
                }
                var text = parts.joined(separator: " ")
                if index % 9 == 0 { text = "https://example\(index % 300).com/\(parts.prefix(3).joined(separator: "-"))" }
                let app = apps[Int(random.next() % UInt64(apps.count))]
                let date = start.addingTimeInterval(Double(index) * 777)
                let prepared = try store.preparer.prepareNow(textSnapshot(text + " #\(index)"))
                _ = try store.insert(prepared, options: InsertOptions(
                    source: SourceApp(bundleID: app.0, name: app.1), createdAt: date, lastCopiedAt: date,
                    inHistory: index % 50 != 0, pinboardID: index % 25 == 0 ? pinboard : nil, deduplicate: false
                ))
            }
        }
    }

    private static func code(_ random: inout SplitMix64) -> String {
        let letters = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<(5 + Int(random.next() % 8))).map { _ in letters[Int(random.next() % UInt64(letters.count))] })
    }

    static let words: [String] = """
        Angebot Lieferschein Rechnung Projekt Projektplan Besprechung Termin Montag Dienstag Mittwoch Donnerstag \
        Freitag Samstag Sonntag Januar Februar März April Mai Juni Juli August September Oktober November Dezember \
        Kunde Kundin Lieferant Lieferung Bestellung Auftrag Vertrag Kündigung Rückmeldung Entwurf Überarbeitung \
        Zusammenfassung Protokoll Ergebnis Auswertung Messung Labor Gebäude Raum Budget Freigabe Ersatzteile Wartung \
        Anlage Software Hardware Server Datenbank Schnittstelle Fehler Meldung Ticket Version Release Startseite \
        Präsentation Folien Bericht Kapitel Methodik Literatur Quelle Zitat Vorlesung Übung Klausur Prüfung Note \
        Semester Studium Hochschule München Berlin Hamburg Köln Frankfurt Stuttgart Straße Hauptstraße Bahnhof Flughafen \
        Hotel Reise Buchung Zug Flug Ticketnummer Sitzplatz Gepäck Passwort Benutzer Konto Zugang Einladung Kalender \
        Erinnerung Aufgabe Liste Einkauf Milch Brot Kaffee Äpfel Butter Käse Wasser Danke Grüße Hallo bitte gerne \
        morgen heute gestern später sofort dringend wichtig optional erledigt offen geplant verschoben abgesagt \
        Telefon Nummer Adresse Postleitzahl IBAN Überweisung Betrag Summe Preis Kosten Rabatt Steuer Netto Brutto \
        Meeting Call Deadline Feedback Review Update Status Team Manager Design Entwicklung Marketing Vertrieb \
        Analyse Strategie Markt Wettbewerb Umsatz Gewinn Quartal Jahresabschluss Bilanz Planung Prognose Risiko
        """.split(separator: " ").map(String.init)
}

/// Deterministic random numbers for test data.
struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
