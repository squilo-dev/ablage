import AblageCore
import AppKit

/// Snapshot scenes of the import. Add scenes here; names should start with "import-".
/// They show the panel right after importing a small synthetic Paste store (never real data).
extension SnapshotRegistry {
    static let importScenes: [SnapshotScene] = [
        SnapshotScene(name: "import-history", owner: "import", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext(populated: false)
            try await ImportSceneFixture.importSample(into: context, scratch: env.directory)
            let model = env.makePanel(context: context)
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        SnapshotScene(name: "import-pinboard", owner: "import", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext(populated: false)
            try await ImportSceneFixture.importSample(into: context, scratch: env.directory)
            let board = try ImportSceneFixture.pinboard(in: context)
            let model = env.makePanel(context: context, list: .pinboard(board))
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
    ]
}

/// A small Paste 7 store with every kind, two source-app colours from Paste and one pinboard.
@MainActor
enum ImportSceneFixture {
    static let pinboardIdentifier = "useful_links_00000000-0000-0000-0000-000000000001"

    static func importSample(into context: AppContext, scratch: URL) async throws {
        let directory = scratch.appendingPathComponent("paste-\(UUID().uuidString)", isDirectory: true)
        let filesDirectory = directory.appendingPathComponent("Dateien", isDirectory: true)
        try FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
        let plan = filesDirectory.appendingPathComponent("Projektplan.txt")
        try "Projektplan\n\n1. Aufbau\n2. Messung\n".write(to: plan, atomically: true, encoding: .utf8)

        let database = try fixture(now: context.now(), plan: plan).write(to: directory)
        let report = try await PasteImporter(temporaryDirectory: scratch).importStore(at: database, into: context.store, dryRun: false)
        guard report.errors.isEmpty, report.skippedCount == 0 else { throw SnapshotError.missingFixture("Paste-Import") }
    }

    static func pinboard(in context: AppContext) throws -> PinboardID {
        guard let board = context.store.pinboards.first(where: { $0.importSourceID == pinboardIdentifier }) else {
            throw SnapshotError.missingFixture("Pinboard aus Paste")
        }
        return board.id
    }

    private static func icon(_ path: String) -> Data? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: path)
        var rect = NSRect(x: 0, y: 0, width: 256, height: 256)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])
    }

    private static func text(_ string: String) -> PasteStoreFixture.Representation {
        .init("public.utf8-plain-text", Data(string.utf8))
    }

    private static func rtf(_ string: String, bold: String) -> PasteStoreFixture.Representation {
        let font = NSFont.systemFont(ofSize: 13)
        let attributed = NSMutableAttributedString(string: string, attributes: [.font: font])
        let range = (string as NSString).range(of: bold)
        attributed.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 13), range: range)
        let data = attributed.rtf(from: NSRange(location: 0, length: attributed.length), documentAttributes: [:]) ?? Data()
        return .init("public.rtf", data)
    }

    static func fixture(now: Date, plan: URL) -> PasteStoreFixture {
        typealias Item = PasteStoreFixture.Item
        // Times stay clear of the relative-time boundaries, so light and dark render the same text.
        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        let day = 24.0 * 60
        let protocolText = "Protokoll Teamrunde\nBeschlossen: Testphase startet am Montag. Offene Punkte gehen an Jana."
        let items: [Item] = [
            Item(identifier: "imp-01", rawType: 4, createdAt: ago(30 * day), timestamp: ago(9 * day), pinboard: pinboardIdentifier,
                 displayOrder: 1, app: "com.apple.Safari",
                 pasteboardItems: [[text("https://www.tum.de/studium/im-studium/das-studium-organisieren")]],
                 preview: .init(url: "https://www.tum.de/studium/im-studium/das-studium-organisieren",
                                urlName: "Das Studium organisieren | TUM",
                                urlIconData: SnapshotDrawing.favicon("T", background: 0x0065BD))),
            Item(identifier: "imp-02", rawType: 5, title: "Mustertext Absage", createdAt: ago(40 * day), timestamp: nil,
                 pinboard: pinboardIdentifier, displayOrder: 0, app: "com.apple.Notes",
                 pasteboardItems: [[text("Vielen Dank für die Einladung. Leider passt der Termin nicht, gern ein anderes Mal.")]]),
            Item(identifier: "imp-03", rawType: 3, createdAt: ago(3 * day), timestamp: ago(3 * day), app: "com.apple.finder",
                 pasteboardItems: [[.init("public.file-url", Data(plan.absoluteString.utf8)), text("Projektplan.txt")]],
                 preview: .init(filePaths: [plan.path])),
            Item(identifier: "imp-04", rawType: 1, createdAt: ago(2 * day), timestamp: ago(2 * day), app: "com.apple.Preview",
                 pasteboardItems: [[.init("public.png", SnapshotDrawing.chartScreenshot()), text("Umsatz Q4")]],
                 storage: .external, preview: .init(imageSize: [1200, 760])),
            Item(identifier: "imp-05", rawType: 5, createdAt: ago(day + 30), timestamp: ago(day + 30), app: "com.apple.TextEdit",
                 pasteboardItems: [[rtf(protocolText, bold: "Beschlossen:"), text(protocolText)]], storage: .compressed),
            Item(identifier: "imp-06", rawType: 4, createdAt: ago(300), timestamp: ago(250), app: "com.apple.Safari",
                 pasteboardItems: [[text("https://www.tagesschau.de/wirtschaft/konjunktur/ifo-index-dezember-100.html")]],
                 preview: .init(url: "https://www.tagesschau.de/wirtschaft/konjunktur/ifo-index-dezember-100.html",
                                urlName: "Ifo-Index: Stimmung in der Wirtschaft hellt sich leicht auf",
                                urlIconData: SnapshotDrawing.favicon("t", background: 0x0A3B7C),
                                urlImageData: SnapshotDrawing.linkPreview())),
            Item(identifier: "imp-07", rawType: 5, createdAt: ago(95), timestamp: ago(95), app: "com.apple.MobileSMS",
                 pasteboardItems: [[text("Treffen wir uns um 15 Uhr am Haupteingang?")]], storage: .lzvn),
            Item(identifier: "imp-08", rawType: 5, createdAt: ago(12.5), timestamp: ago(12.5), app: "com.apple.Notes",
                 pasteboardItems: [[text("#2A9D8F")]]),
            Item(identifier: "imp-09", rawType: 5, createdAt: ago(0.4), timestamp: ago(0.4), app: "com.apple.mail",
                 pasteboardItems: [[text("Bitte bis Freitag Rückmeldung zum Entwurf.")]]),
        ]
        return PasteStoreFixture(
            apps: [
                .init(bundleID: "com.apple.Safari", name: "Safari", iconPNG: icon("/Applications/Safari.app"), rawColor: 0xFF62_A9F5),
                .init(bundleID: "com.apple.Notes", name: "Notizen", iconPNG: icon("/System/Applications/Notes.app"), rawColor: 0xFFF7_CE0F),
                .init(bundleID: "com.apple.finder", name: "Finder", iconPNG: icon("/System/Library/CoreServices/Finder.app"),
                      rawColor: 0xFF62_A9F5),
                .init(bundleID: "com.apple.Preview", name: "Vorschau", iconPNG: icon("/System/Applications/Preview.app"),
                      rawColor: 0xFF00_C7F7),
                .init(bundleID: "com.apple.TextEdit", name: "TextEdit", iconPNG: icon("/System/Applications/TextEdit.app")),
                .init(bundleID: "com.apple.MobileSMS", name: "Nachrichten", iconPNG: icon("/System/Applications/Messages.app"),
                      rawColor: 0xFF0D_D04B),
                .init(bundleID: "com.apple.mail", name: "Mail", iconPNG: icon("/System/Applications/Mail.app"), rawColor: 0xFF62_A9F5),
            ],
            pinboards: [.init(identifier: pinboardIdentifier, name: "Nützliche Links", colorCode: 0xF0_554D, index: 1)],
            items: items
        )
    }
}
