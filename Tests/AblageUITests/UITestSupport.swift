import AppKit
import Foundation
@testable import AblageCore
@testable import AblageUI

/// A temporary directory removed on deinit. Root: `ABLAGE_TEST_TMPDIR` or the system temp dir.
final class TempDir: Sendable {
    let url: URL

    init() {
        let base = ProcessInfo.processInfo.environment["ABLAGE_TEST_TMPDIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        url = base.appendingPathComponent("ablage-uitest-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

/// A context over a fresh store: own defaults suite in the temp dir, private named pasteboard, no monitor,
/// no Accessibility, no keystrokes. Keep the returned `TempDir` alive for the test's duration.
@MainActor
func makeContext() throws -> (AppContext, TempDir) {
    let dir = TempDir()
    let store = try ItemStore(location: DataLocation(root: dir.url))
    let defaults = UserDefaults(suiteName: dir.url.appendingPathComponent("preferences").path)!
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("local.ablage.uitest.\(UUID().uuidString)"))
    let context = AppContext(
        environment: AblageEnvironment(dataDirectory: dir.url, pasteboardName: pasteboard.name.rawValue, hotKeysDisabled: true),
        store: store, defaults: defaults, pasteboard: pasteboard, monitorEnabled: false, isSnapshot: true
    )
    context.pasteService.isAccessibilityTrusted = { false }
    context.pasteService.postKeystroke = { false }
    return (context, dir)
}

/// Inserts plain-text items in order; returns their ids (the last one is newest, i.e. first in the list).
@MainActor
func insertTexts(_ texts: [String], into store: ItemStore) throws -> [ItemID] {
    try texts.map { text in
        let snapshot = PasteboardSnapshot(items: [
            PasteboardSnapshot.Item(representations: [.init(type: PasteboardTypes.utf8PlainText, data: Data(text.utf8))]),
        ])
        return try store.insert(try store.preparer.prepareNow(snapshot)).item.id
    }
}

/// Wall-clock limits in tests. Shared CI machines (`CI` is set there) run many tests at once and can stall a
/// thread for seconds, so their limits are five times wider. Locally the limits stay tight.
enum TestTiming {
    static let factor = ProcessInfo.processInfo.environment["CI"] == nil ? 1 : 5

    static func limit(_ duration: Duration) -> Duration { duration * factor }
}
