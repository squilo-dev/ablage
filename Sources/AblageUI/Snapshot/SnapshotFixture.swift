import AblageCore
import AppKit

/// Realistic German fixture data for snapshots: ~30 items of every kind from real app bundles,
/// three pinboards, one long text, rich text, images, colours, links (with and without preview), files.
public struct SnapshotFixture: Sendable {
    public var pinboards: [String: PinboardID] = [:]
    public var items: [String: ItemID] = [:]

    public init() {}

    public func pinboard(_ name: String) throws -> PinboardID {
        guard let id = pinboards[name] else { throw SnapshotError.missingFixture(name) }
        return id
    }

    public func item(_ key: String) throws -> ItemID {
        guard let id = items[key] else { throw SnapshotError.missingFixture(key) }
        return id
    }

    static let apps: [String: (String, String)] = [
        "safari": ("com.apple.Safari", "/Applications/Safari.app"),
        "chrome": ("com.google.Chrome", "/Applications/Google Chrome.app"),
        "mail": ("com.apple.mail", "/System/Applications/Mail.app"),
        "notes": ("com.apple.Notes", "/System/Applications/Notes.app"),
        "finder": ("com.apple.finder", "/System/Library/CoreServices/Finder.app"),
        "terminal": ("com.apple.Terminal", "/System/Applications/Utilities/Terminal.app"),
        "preview": ("com.apple.Preview", "/System/Applications/Preview.app"),
        "messages": ("com.apple.MobileSMS", "/System/Applications/Messages.app"),
        "textedit": ("com.apple.TextEdit", "/System/Applications/TextEdit.app"),
        "calendar": ("com.apple.iCal", "/System/Applications/Calendar.app"),
        "freeform": ("com.apple.freeform", "/System/Applications/Freeform.app"),
        "colormeter": ("com.apple.DigitalColorMeter", "/System/Applications/Utilities/Digital Color Meter.app"),
        "word": ("com.microsoft.Word", "/Applications/Microsoft Word.app"),
        "reminders": ("com.apple.reminders", "/System/Applications/Reminders.app"),
    ]

    static let appNames: [String: String] = [
        "safari": "Safari", "chrome": "Google Chrome", "mail": "Mail", "notes": "Notizen", "finder": "Finder",
        "terminal": "Terminal", "preview": "Vorschau", "messages": "Nachrichten", "textedit": "TextEdit",
        "calendar": "Kalender", "freeform": "Freeform", "colormeter": "Digital Color Meter",
        "word": "Microsoft Word", "reminders": "Erinnerungen",
    ]

    static let longText = """
        Hallo zusammen,

        anbei die Zusammenfassung unserer Abstimmung von heute Vormittag. Wir verschieben den Start der \
        Testphase auf Montag, den 14. Dezember, weil die Lieferung der Messgeräte erst am Freitag eintrifft. \
        Bis dahin prüft Jana die Anschlüsse im Labor, und Tobias stimmt die Zugänge mit der IT ab.

        Offene Punkte:
        1. Raumbuchung für die Auswertung (zwei Tage, Gebäude 3)
        2. Freigabe des Budgets für die Ersatzteile
        3. Termin mit dem Lieferanten zur Abnahme

        Bitte gebt mir bis Donnerstag Bescheid, ob der neue Zeitplan für euch passt. Bei Fragen erreicht ihr \
        mich am besten telefonisch.

        Viele Grüße
        Jonas
        """

    static func richTextRTF() -> NSAttributedString {
        let result = NSMutableAttributedString()
        func add(_ text: String, _ font: NSFont, _ color: NSColor = .black, underline: Bool = false) {
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            if underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            result.append(NSAttributedString(string: text, attributes: attributes))
        }
        let base = NSFont.systemFont(ofSize: 13)
        let bold = NSFont.boldSystemFont(ofSize: 13)
        let italic = NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
        add("Protokoll Teamrunde\n", NSFont.boldSystemFont(ofSize: 18))
        add("Datum: ", bold)
        add("Donnerstag, 3. Dezember\n\n", base)
        add("Beschlüsse\n", bold, NSColor(srgbRed: 0.85, green: 0.25, blue: 0.2, alpha: 1))
        add("• Release 1.4 geht am ", base)
        add("Montag", bold)
        add(" raus\n", base)
        add("• Neue Startseite ", base)
        add("vorerst zurückgestellt\n", italic)
        add("• Feedback bis Freitag an ", base)
        add("Jana", base, NSColor(srgbRed: 0.1, green: 0.4, blue: 0.9, alpha: 1), underline: true)
        add("\n\nNächste Runde: 10. Dezember, 10 Uhr", base)
        return result
    }

    /// Fills `store`. Items are inserted oldest first with explicit times relative to `now`.
    @MainActor
    static func populate(store: ItemStore, filesDirectory: URL, now: Date) async throws -> SnapshotFixture {
        var fixture = SnapshotFixture()
        let resolver = AppResolver(store: store)
        for (key, value) in apps {
            let url = URL(fileURLWithPath: value.1)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            await resolver.ensureInfo(for: SourceApp(bundleID: value.0, name: appNames[key] ?? key, bundleURL: url))
        }

        let arbeit = try store.createPinboard(name: "Arbeit", color: .blue)
        let uni = try store.createPinboard(name: "Uni", color: .green)
        let privat = try store.createPinboard(name: "Privat", color: .orange)
        fixture.pinboards = ["Arbeit": arbeit.id, "Uni": uni.id, "Privat": privat.id]

        try FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
        let invoice = filesDirectory.appendingPathComponent("Rechnung_2026-117.pdf")
        try SnapshotDrawing.invoicePDF(at: invoice)
        let plan = filesDirectory.appendingPathComponent("Projektplan.txt")
        try "Projektplan Testphase\n\n1. Aufbau\n2. Messung\n3. Auswertung\n".write(to: plan, atomically: true, encoding: .utf8)
        let photo = filesDirectory.appendingPathComponent("Hafen am Abend.png")
        try SnapshotDrawing.landscape(width: 800, height: 500).write(to: photo)
        let notes = filesDirectory.appendingPathComponent("Notizen Vorlesung.md")
        try "# Vorlesung 7\n\n- Lineare Programme\n- Dualität\n".write(to: notes, atomically: true, encoding: .utf8)

        struct Entry {
            var key: String
            var snapshot: PasteboardSnapshot
            var app: String?
            var minutesAgo: Double
            var title: String? = nil
            var board: PinboardID? = nil
            var inHistory = true
            var linkTitle: String? = nil
            var icon: Data? = nil
            var image: Data? = nil
        }
        let day = 24.0 * 60
        let entries: [Entry] = [
            Entry(key: "old-link", snapshot: SnapshotBuilder.link(URL(string: "https://www.bahn.de/buchung/fahrplan/suche")!),
                  app: "chrome", minutesAgo: 40 * day),
            Entry(key: "shopping", snapshot: SnapshotBuilder.text("Einkaufsliste: Milch, Eier, Vollkornbrot, Äpfel, Kaffee, Spülmittel"),
                  app: "reminders", minutesAgo: 26 * day, board: privat.id),
            Entry(key: "iban", snapshot: SnapshotBuilder.text("DE89 3704 0044 0532 0130 00"), app: "notes",
                  minutesAgo: 19 * day, title: "IBAN Vermieter", board: privat.id, inHistory: false),
            Entry(key: "lecture-notes", snapshot: SnapshotBuilder.files([notes]), app: "finder", minutesAgo: 12 * day, board: uni.id),
            Entry(key: "color-teal", snapshot: SnapshotBuilder.color(hex: "#2A9D8F")!, app: "freeform", minutesAgo: 9 * day),
            Entry(key: "tum-link", snapshot: SnapshotBuilder.link(URL(string: "https://www.tum.de/studium/im-studium/das-studium-organisieren")!),
                  app: "safari", minutesAgo: 6 * day, board: uni.id, linkTitle: "Das Studium organisieren | TUM",
                  icon: SnapshotDrawing.favicon("T", background: 0x0065BD)),
            Entry(key: "formula", snapshot: SnapshotBuilder.text("max z = 3x₁ + 5x₂\nu. d. N. x₁ ≤ 4, 2x₂ ≤ 12, 3x₁ + 2x₂ ≤ 18"),
                  app: "notes", minutesAgo: 5 * day, board: uni.id),
            Entry(key: "address", snapshot: SnapshotBuilder.text("Arcisstraße 21\n80333 München"), app: "calendar",
                  minutesAgo: 3 * day + 120),
            Entry(key: "chart", snapshot: SnapshotBuilder.image(SnapshotDrawing.chartScreenshot()), app: "preview",
                  minutesAgo: 2 * day + 300, title: "Umsatz Q4", board: arbeit.id),
            Entry(key: "word-rich", snapshot: SnapshotBuilder.richText(NSAttributedString(
                string: "Angebot für die Wartung der Anlage, gültig bis 31.12.",
                attributes: [.font: NSFont.systemFont(ofSize: 12)])), app: "word", minutesAgo: 2 * day),
            Entry(key: "brew", snapshot: SnapshotBuilder.text("brew upgrade --greedy && brew cleanup"), app: "terminal",
                  minutesAgo: day + 400),
            Entry(key: "invoice", snapshot: SnapshotBuilder.files([invoice]), app: "finder", minutesAgo: day + 200,
                  title: "Rechnung November", board: arbeit.id),
            Entry(key: "swiftui-link", snapshot: SnapshotBuilder.link(URL(string: "https://developer.apple.com/documentation/swiftui/scrollview")!),
                  app: "safari", minutesAgo: day + 60),
            Entry(key: "thanks", snapshot: SnapshotBuilder.text("Danke dir, bis morgen!"), app: "messages", minutesAgo: 600),
            Entry(key: "long-mail", snapshot: SnapshotBuilder.text(longText), app: "mail", minutesAgo: 300),
            Entry(key: "git", snapshot: SnapshotBuilder.text("git log --oneline --graph --decorate | head -20"),
                  app: "terminal", minutesAgo: 190),
            Entry(key: "files", snapshot: SnapshotBuilder.files([plan, invoice, photo]), app: "finder", minutesAgo: 125),
            Entry(key: "photo", snapshot: SnapshotBuilder.image(SnapshotDrawing.landscape()), app: "preview", minutesAgo: 62),
            Entry(key: "protocol", snapshot: SnapshotBuilder.richText(richTextRTF()), app: "textedit", minutesAgo: 35,
                  title: "Protokoll", board: arbeit.id),
            Entry(key: "color-orange", snapshot: SnapshotBuilder.color(hex: "#FF6B35")!, app: "colormeter", minutesAgo: 12),
            Entry(key: "news-link", snapshot: SnapshotBuilder.link(URL(string: "https://www.tagesschau.de/wirtschaft/konjunktur/ifo-index-dezember-100.html")!),
                  app: "safari", minutesAgo: 4, linkTitle: "Ifo-Index: Stimmung in der Wirtschaft hellt sich leicht auf",
                  icon: SnapshotDrawing.favicon("t", background: 0x0A3B7C), image: SnapshotDrawing.linkPreview()),
            Entry(key: "meeting", snapshot: SnapshotBuilder.text("Treffen wir uns um 15 Uhr am Haupteingang?"),
                  app: "messages", minutesAgo: 0.3),
        ]
        var extras: [Entry] = []
        let olderTexts = [
            ("Bitte bis Freitag Rückmeldung zum Entwurf.", "mail"), ("Tisch für 4 Personen, 19:30", "messages"),
            ("ssh-keygen -t ed25519 -C \"laptop\"", "terminal"), ("Kapitel 3 überarbeiten: Methodik kürzen", "notes"),
            ("Paketnummer 00340434161094042557", "safari"), ("WLAN: Gast-5G, Passwort steht am Empfang", "notes"),
        ]
        for (index, text) in olderTexts.enumerated() {
            extras.append(Entry(key: "older-\(index)", snapshot: SnapshotBuilder.text(text.0), app: text.1,
                                minutesAgo: Double(30 + index * 3) * day))
        }

        for entry in (extras.reversed() + entries) {
            let date = now.addingTimeInterval(-entry.minutesAgo * 60)
            let source = entry.app.flatMap { key -> SourceApp? in
                guard let app = apps[key] else { return nil }
                return SourceApp(bundleID: app.0, name: appNames[key] ?? key, bundleURL: URL(fileURLWithPath: app.1))
            }
            let result = try await store.insert(entry.snapshot, options: InsertOptions(
                source: source, title: entry.title, createdAt: date, lastCopiedAt: date,
                inHistory: entry.inHistory, pinboardID: entry.board, deduplicate: false
            ))
            let id = result.item.id
            fixture.items[entry.key] = id
            if entry.linkTitle != nil || entry.icon != nil || entry.image != nil {
                try store.setLinkMetadata(for: id, title: entry.linkTitle, iconData: entry.icon, imageData: entry.image)
            } else if entry.snapshot.items.first?.data(for: PasteboardTypes.url) != nil {
                try store.setLinkMetadata(for: id, title: nil, iconData: nil, imageData: nil)
            }
        }
        return fixture
    }
}
