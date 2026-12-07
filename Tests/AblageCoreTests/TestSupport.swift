import AppKit
import Foundation
@testable import AblageCore

/// A temporary directory removed on deinit. Root: `ABLAGE_TEST_TMPDIR` or the system temp dir.
final class TempDir: Sendable {
    let url: URL

    init() {
        let base = ProcessInfo.processInfo.environment["ABLAGE_TEST_TMPDIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        url = base.appendingPathComponent("ablage-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Defaults in a temp dir (path-based suite), so tests leave no files in ~/Library/Preferences.
/// Keep the returned `TempDir` alive for the test's duration.
func makeDefaults() -> (UserDefaults, TempDir) {
    let dir = TempDir()
    return (UserDefaults(suiteName: dir.url.appendingPathComponent("preferences").path)!, dir)
}

/// A store in a fresh temp dir. Keep the returned `TempDir` alive for the test's duration.
@MainActor
func makeStore() throws -> (ItemStore, TempDir) {
    let dir = TempDir()
    let store = try ItemStore(location: DataLocation(root: dir.url))
    return (store, dir)
}

/// A private named pasteboard. Call `releaseGlobally()` when done.
func makePasteboard() -> NSPasteboard {
    NSPasteboard(name: NSPasteboard.Name("local.ablage.test.\(UUID().uuidString)"))
}

/// Snapshot with one pasteboard item of the given (type, data) pairs.
func snapshot(_ reps: [(String, Data)]) -> PasteboardSnapshot {
    PasteboardSnapshot(items: [PasteboardSnapshot.Item(representations: reps.map { .init(type: $0.0, data: $0.1) })])
}

func textSnapshot(_ text: String) -> PasteboardSnapshot {
    snapshot([(PasteboardTypes.utf8PlainText, Data(text.utf8))])
}

/// A small solid-colour PNG.
func makePNG(width: Int, height: Int, red: CGFloat = 1, green: CGFloat = 0, blue: CGFloat = 0) -> Data {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ImageProcessing.pngData(context.makeImage()!)!
}

func makeCGImage(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) -> CGImage {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
}

/// One-page PDF of the given size in points.
func makePDF(width: CGFloat, height: CGFloat) -> Data {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: width, height: height)
    let consumer = CGDataConsumer(data: data as CFMutableData)!
    let context = CGContext(consumer: consumer, mediaBox: &box, nil)!
    context.beginPDFPage(nil)
    context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    context.fill(CGRect(x: 10, y: 10, width: width - 20, height: height - 20))
    context.endPDFPage()
    context.closePDF()
    return data as Data
}

func rtfData(_ string: String, bold: Bool = true) -> Data {
    let font = bold ? NSFont.boldSystemFont(ofSize: 13) : NSFont.systemFont(ofSize: 13)
    let attributed = NSAttributedString(string: string, attributes: [.font: font])
    return attributed.rtf(from: NSRange(location: 0, length: attributed.length), documentAttributes: [:])!
}

let testSource = SourceApp(bundleID: "local.ablage.tests", name: "Testquelle")

/// Wall-clock limits in tests. Shared CI machines (`CI` is set there) run many tests at once and can stall a
/// thread for seconds, so their limits are five times wider. Locally the limits stay tight.
enum TestTiming {
    static let factor = ProcessInfo.processInfo.environment["CI"] == nil ? 1 : 5

    static func limit(_ duration: Duration) -> Duration { duration * factor }
}
