import AblageCore
import AppKit
import QuickLookThumbnailing
import SwiftUI

/// Images and rich text for cards: app icons, thumbnails, link images, file icons, QuickLook thumbnails.
///
/// Decoded results are cached. Blob reads and RTF parsing run off the main actor.
/// `waitUntilIdle()` lets the snapshot harness render only after everything has loaded.
@MainActor
public final class CardImageCache {
    public enum Key: Hashable, Sendable {
        case blob(BlobRef)
        case quickLook(path: String, side: Int)
    }

    private let store: ItemStore
    private let images = NSCache<NSString, NSImage>()
    private var appIcons: [String: NSImage] = [:]
    private var misses: Set<Key> = []
    private var inflight: [Key: Task<NSImage?, Never>] = [:]
    private var richTexts: [String: AttributedString] = [:]
    private var richInflight: [String: Task<AttributedString?, Never>] = [:]

    public init(store: ItemStore) {
        self.store = store
        images.countLimit = 400
    }

    // MARK: App icons

    public func appIcon(_ bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let icon = appIcons[bundleID] { return icon }
        guard let data = store.app(bundleID)?.iconPNG, let image = NSImage(data: data) else { return nil }
        appIcons[bundleID] = image
        return image
    }

    /// Forget cached app icons (after `.apps` changes).
    public func invalidateAppIcons() {
        appIcons.removeAll()
    }

    // MARK: Images

    public func cached(_ key: Key) -> NSImage? {
        images.object(forKey: name(key) as NSString)
    }

    /// Loads (or returns the cached) image. Returns nil when the source has no image.
    public func image(_ key: Key) async -> NSImage? {
        if let hit = cached(key) { return hit }
        if misses.contains(key) { return nil }
        if let task = inflight[key] { return await task.value }
        let task = Task<NSImage?, Never> { await self.load(key) }
        inflight[key] = task
        let image = await task.value
        inflight[key] = nil
        if let image {
            images.setObject(image, forKey: name(key) as NSString)
        } else {
            misses.insert(key)
        }
        return image
    }

    private func load(_ key: Key) async -> NSImage? {
        switch key {
        case .blob(let ref):
            let blobs = store.blobStore
            let data = await Task.detached(priority: .userInitiated) { blobs.data(for: ref) }.value
            return data.flatMap(NSImage.init(data:))
        case .quickLook(let path, let side):
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            let request = QLThumbnailGenerator.Request(
                fileAt: url, size: CGSize(width: side, height: side), scale: 2, representationTypes: .thumbnail
            )
            let cgImage: CGImage? = await withCheckedContinuation { continuation in
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                    continuation.resume(returning: representation?.cgImage)
                }
            }
            return cgImage.map { NSImage(cgImage: $0, size: CGSize(width: CGFloat($0.width) / 2, height: CGFloat($0.height) / 2)) }
        }
    }

    /// File icon from the workspace (fast, synchronous).
    public func fileIcon(_ url: URL) -> NSImage {
        let key = "icon:" + url.path
        if let hit = images.object(forKey: key as NSString) { return hit }
        let icon = FileManager.default.fileExists(atPath: url.path)
            ? NSWorkspace.shared.icon(forFile: url.path)
            : NSWorkspace.shared.icon(for: .data)
        images.setObject(icon, forKey: key as NSString)
        return icon
    }

    // MARK: Rich text

    public func cachedRichText(for item: ClipItem) -> AttributedString? {
        richTexts[richKey(item)]
    }

    /// Card preview of a rich text item (first ~1500 characters, sizes scaled for cards).
    public func richText(for item: ClipItem, baseSize: CGFloat) async -> AttributedString? {
        let key = richKey(item)
        if let hit = richTexts[key] { return hit }
        if let task = richInflight[key] { return await task.value }
        let reps = store.representations(of: item.id)
        let preferred = [PasteboardTypes.rtfd, PasteboardTypes.rtf]
        guard let rep = preferred.lazy.compactMap({ type in reps.first { $0.type == type } }).first else { return nil }
        let blobs = store.blobStore
        let storage = rep.storage
        let type = rep.type
        let task = Task<AttributedString?, Never> {
            await Task.detached(priority: .userInitiated) {
                guard let data = blobs.data(for: storage) else { return nil }
                let docType: NSAttributedString.DocumentType = type == PasteboardTypes.rtfd ? .rtfd : .rtf
                guard let ns = try? NSAttributedString(data: data, options: [.documentType: docType], documentAttributes: nil) else {
                    return nil
                }
                return RichTextPreview.cardText(from: ns, baseSize: baseSize)
            }.value
        }
        richInflight[key] = task
        let result = await task.value
        richInflight[key] = nil
        if let result { richTexts[key] = result }
        return result
    }

    private func richKey(_ item: ClipItem) -> String {
        "\(item.id.uuidString)-\(item.updatedAt.timeIntervalSince1970)"
    }

    // MARK: Snapshot support

    /// Waits until no image or rich text load is running.
    public func waitUntilIdle() async {
        while !inflight.isEmpty || !richInflight.isEmpty {
            for task in Array(inflight.values) { _ = await task.value }
            for task in Array(richInflight.values) { _ = await task.value }
            await Task.yield()
        }
    }

    private func name(_ key: Key) -> String {
        switch key {
        case .blob(let ref): "blob:" + ref.rawValue
        case .quickLook(let path, let side): "ql:\(side):" + path
        }
    }
}

/// Converts rich text for a card: keeps bold, italic, underline, strikethrough, monospace, relative sizes and
/// clearly coloured text; drops black/white text colours so the card stays readable in light and dark mode.
enum RichTextPreview {
    static let maxCharacters = 1500

    nonisolated static func cardText(from source: NSAttributedString, baseSize: CGFloat) -> AttributedString {
        let length = min(source.length, maxCharacters)
        let ns = source.attributedSubstring(from: NSRange(location: 0, length: length))
        let string = ns.string as NSString
        var result = AttributedString()
        ns.enumerateAttributes(in: NSRange(location: 0, length: ns.length)) { attributes, range, _ in
            var run = AttributedString(string.substring(with: range))
            var size = baseSize
            var weight: Font.Weight = .regular
            var italic = false
            var mono = false
            if let font = attributes[.font] as? NSFont {
                size = min(max(font.pointSize / 13 * baseSize, baseSize - 2), baseSize * 1.6)
                let traits = font.fontDescriptor.symbolicTraits
                if traits.contains(.bold) { weight = .semibold }
                if traits.contains(.italic) { italic = true }
                if traits.contains(.monoSpace) { mono = true }
            }
            var font = Font.system(size: size, weight: weight, design: mono ? .monospaced : .default)
            if italic { font = font.italic() }
            run.font = font
            if let color = attributes[.foregroundColor] as? NSColor, let rgb = color.usingColorSpace(.sRGB) {
                let maxC = max(rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
                let minC = min(rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
                if maxC - minC > 0.25 { run.foregroundColor = Color(nsColor: rgb) }
            }
            if let underline = attributes[.underlineStyle] as? Int, underline != 0 { run.underlineStyle = .single }
            if let strike = attributes[.strikethroughStyle] as? Int, strike != 0 { run.strikethroughStyle = .single }
            result += run
        }
        return result
    }
}
