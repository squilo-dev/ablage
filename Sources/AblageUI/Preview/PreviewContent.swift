import AblageCore
import AppKit

/// What the preview shows for an item (SPEC §7 "Vorschau").
public enum PreviewKind: Equatable, Sendable {
    case text(rich: Bool)
    case image
    case link
    /// One file: Quick Look.
    case file
    /// Several files: a list.
    case files
    case color
    /// "Vorschau nicht verfügbar."
    case unavailable

    public static func of(_ item: ClipItem) -> PreviewKind {
        switch item.kind {
        case .text:
            if item.isRichText { return .text(rich: true) }
            return item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .unavailable : .text(rich: false)
        case .image:
            return .image
        case .link:
            return item.url == nil ? .unavailable : .link
        case .file:
            switch item.fileURLs.count {
            case 0: return .unavailable
            case 1: return .file
            default: return .files
            }
        case .color:
            return item.colorHex.flatMap(RGB.init(hex:)) == nil ? .unavailable : .color
        }
    }
}

/// Loaded content of the previewed item.
enum PreviewPayload {
    case text(NSAttributedString)
    case image(NSImage)
    case link(LinkPayload)
    case file(FilePayload)
    case files([FilePayload])
    case color(RGB)
    case unavailable
}

struct LinkPayload {
    var url: URL
    var title: String?
    var icon: NSImage?
    var image: NSImage?
}

struct FilePayload: Identifiable {
    var url: URL
    var exists: Bool
    var isDirectory: Bool
    var size: Int64?
    var icon: NSImage
    /// Quick Look thumbnail, only loaded for snapshots (live previews use `QLPreviewView`).
    var thumbnail: NSImage?

    var id: URL { url }
    var name: String { url.lastPathComponent }
    /// Parent folder with `~` for the home folder.
    var folder: String { (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
}

/// Loads preview content. Blob reads happen on the main actor (like the rest of the store); RTF parsing runs off it.
@MainActor
enum PreviewLoader {
    /// Longest text shown; longer texts are cut (the item itself keeps everything).
    static let maxTextLength = 2_000_000

    static func load(_ item: ClipItem, context: AppContext) async -> PreviewPayload {
        let store = context.store
        switch PreviewKind.of(item) {
        case .unavailable:
            return .unavailable
        case .text(let rich):
            if rich, let attributed = await richText(of: item, store: store) {
                return .text(attributed)
            }
            let plain = store.plainText(of: item)
            guard !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .unavailable }
            return .text(PreviewText.plain(String(plain.prefix(maxTextLength))))
        case .image:
            guard let (_, data) = store.primaryImage(of: item.id), let image = NSImage(data: data),
                  image.size.width > 0, image.size.height > 0 else { return .unavailable }
            return .image(image)
        case .link:
            guard let url = item.url else { return .unavailable }
            var payload = LinkPayload(url: url, title: item.linkTitle?.trimmingCharacters(in: .whitespacesAndNewlines))
            if payload.title?.isEmpty == true { payload.title = nil }
            if let ref = item.linkIconRef { payload.icon = await context.images.image(.blob(ref)) }
            if let ref = item.linkImageRef { payload.image = await context.images.image(.blob(ref)) }
            return .link(payload)
        case .file:
            guard let url = item.fileURLs.first else { return .unavailable }
            var file = filePayload(url, images: context.images)
            if context.isSnapshot, file.exists {
                file.thumbnail = await context.images.image(.quickLook(path: url.path, side: 640))
            }
            return .file(file)
        case .files:
            return .files(item.fileURLs.map { filePayload($0, images: context.images) })
        case .color:
            guard let rgb = item.colorHex.flatMap(RGB.init(hex:)) else { return .unavailable }
            return .color(rgb)
        }
    }

    static func filePayload(_ url: URL, images: CardImageCache) -> FilePayload {
        var isDirectory: ObjCBool = false
        let exists = url.isFileURL && FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        let attributes = exists && !isDirectory.boolValue ? try? FileManager.default.attributesOfItem(atPath: url.path) : nil
        let size = (attributes?[.size] as? NSNumber)?.int64Value
        return FilePayload(url: url, exists: exists, isDirectory: isDirectory.boolValue, size: size,
                           icon: images.fileIcon(url), thumbnail: nil)
    }

    /// The item's RTFD or RTF, parsed off the main actor, colours adapted for light and dark mode.
    static func richText(of item: ClipItem, store: ItemStore) async -> NSAttributedString? {
        let reps = store.representations(of: item.id)
        let preferred = [PasteboardTypes.rtfd, PasteboardTypes.rtf]
        guard let rep = preferred.lazy.compactMap({ type in reps.first { $0.type == type } }).first,
              let data = store.data(for: rep) else { return nil }
        let documentType: NSAttributedString.DocumentType = rep.type == PasteboardTypes.rtfd ? .rtfd : .rtf
        let parsed = await Task.detached(priority: .userInitiated) { () -> SendableAttributedString? in
            guard let source = try? NSAttributedString(
                data: data, options: [.documentType: documentType], documentAttributes: nil
            ), source.length > 0 else { return nil }
            return SendableAttributedString(PreviewText.adapt(source))
        }.value
        return parsed?.value
    }
}

/// An immutable attributed string handed from the parsing task to the main actor. `NSAttributedString` is
/// immutable and safe to read from any thread once created.
struct SendableAttributedString: @unchecked Sendable {
    let value: NSAttributedString

    init(_ value: NSAttributedString) {
        self.value = value
    }
}

/// Text styling for the preview.
enum PreviewText {
    static let fontSize: CGFloat = 14

    static func plain(_ string: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2.5
        return NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ])
    }

    /// Keeps fonts, sizes, styles and clearly coloured text. Black, white and grey text becomes `labelColor` and
    /// grey or white backgrounds are dropped, so rich text stays readable in light and dark mode.
    nonisolated static func adapt(_ source: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: source)
        let whole = NSRange(location: 0, length: result.length)
        result.enumerateAttribute(.foregroundColor, in: whole) { value, range, _ in
            if let color = value as? NSColor, isColorful(color) { return }
            result.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
        }
        result.enumerateAttribute(.backgroundColor, in: whole) { value, range, _ in
            guard let color = value as? NSColor, !isColorful(color) else { return }
            result.removeAttribute(.backgroundColor, range: range)
        }
        result.enumerateAttribute(.font, in: whole) { value, range, _ in
            if value == nil { result.addAttribute(.font, value: NSFont.systemFont(ofSize: fontSize), range: range) }
        }
        return result
    }

    /// True for colours with a visible hue (not black, white or grey).
    nonisolated static func isColorful(_ color: NSColor) -> Bool {
        guard let rgb = color.usingColorSpace(.sRGB), rgb.alphaComponent > 0.05 else { return false }
        let maxC = max(rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
        let minC = min(rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
        return maxC - minC > 0.25
    }
}
