import AppKit
import Foundation

/// Result of classifying a pasteboard snapshot.
public struct Classification: Hashable, Sendable {
    public var kind: ItemKind
    /// Plain text for preview/search, capped at `ContentClassifier.maxStoredTextLength`.
    public var text: String
    /// Character count of the full plain text.
    public var charCount: Int
    public var isRichText: Bool
    public var url: URL?
    /// Title that came with a URL (`public.url-name`).
    public var linkTitle: String?
    /// `#RRGGBB`
    public var colorHex: String?
    public var fileURLs: [URL]
    /// Type of the representation used for thumbnail and checksum (kind `.image`).
    public var imageType: String?
    /// sha256 hex of the normalised content.
    public var checksum: String
}

/// Decides the item kind and extracts plain text (SPEC §3).
///
/// Precedence: file URLs → NSColor type → non-empty plain text (hex colour → single URL → URL type → text)
/// → image data → URL type → rich text → unknown (text with empty preview).
/// A copy with several pasteboard items uses all of them: their texts are joined with newlines, and the checksum
/// covers every item, so two multi-item copies that only share the first item stay apart.
/// Pure and thread-safe.
public enum ContentClassifier {
    public static let maxStoredTextLength = 100_000

    public static func classify(_ snapshot: PasteboardSnapshot) -> Classification {
        let fileURLs = fileURLs(in: snapshot)
        if !fileURLs.isEmpty {
            let text = fileURLs.map { $0.isFileURL ? $0.path : $0.absoluteString }.joined(separator: "\n")
            return make(.file, text: text, fileURLs: fileURLs,
                        checksumBody: text)
        }

        if let data = snapshot.firstData(for: PasteboardTypes.color), let hex = colorHex(fromArchivedColor: data) {
            let text = plainText(in: snapshot).flatMap { colorHex(fromText: $0) == hex ? $0.trimmed : nil } ?? hex
            return make(.color, text: text, colorHex: hex, checksumBody: hex)
        }

        let urlType = urlFromURLType(in: snapshot)
        let urlName = snapshot.firstData(for: PasteboardTypes.urlName).flatMap(decodeUTF8)?.trimmed.nilIfEmpty

        if let plain = plainText(in: snapshot), !plain.trimmed.isEmpty {
            if let hex = colorHex(fromText: plain) {
                return make(.color, text: plain.trimmed, colorHex: hex, checksumBody: hex)
            }
            if let url = linkURL(fromText: plain) {
                return make(.link, text: plain.trimmed, url: url, linkTitle: urlName, checksumBody: url.absoluteString)
            }
            if let urlType, !plain.contains("\n"), plain.count <= 2_048 {
                let title = urlName ?? (plain.trimmed == urlType.absoluteString ? nil : plain.trimmed)
                return make(.link, text: urlType.absoluteString, url: urlType, linkTitle: title,
                            checksumBody: urlType.absoluteString)
            }
            let rich = snapshot.allTypes.contains { PasteboardTypes.richTextTypes.contains($0) }
            return make(.text, text: plain, isRichText: rich, checksumBody: plain)
        }

        if let imageType = preferredImageType(in: snapshot), let data = snapshot.firstData(for: imageType) {
            return make(.image, text: "", imageType: imageType, checksumBody: imageChecksumBody(snapshot, first: data))
        }

        if let urlType {
            return make(.link, text: urlType.absoluteString, url: urlType, linkTitle: urlName,
                        checksumBody: urlType.absoluteString)
        }

        if let rich = richPlainText(in: snapshot) {
            return make(.text, text: rich, isRichText: true, checksumBody: rich)
        }

        // Unknown or empty content: keep it as text without preview, checksum over all raw data.
        return make(.text, text: plainText(in: snapshot) ?? "", checksumBody: rawDigest(snapshot), checksumKind: "raw")
    }

    // MARK: Rules

    /// The colour rule: exactly 6 hex digits, with `#` or containing at least one letter A–F.
    /// `123456` (e.g. an OTP), `#FFF`, `rgb()`, names and hex inside other text stay text.
    /// Returns `#RRGGBB` uppercase.
    public static func colorHex(fromText text: String) -> String? {
        var body = Substring(text.trimmed)
        let hasHash = body.hasPrefix("#")
        if hasHash { body = body.dropFirst() }
        guard body.count == 6, body.allSatisfy(\.isASCIIHexDigit) else { return nil }
        guard hasHash || body.contains(where: \.isASCIIHexLetter) else { return nil }
        return "#" + body.uppercased()
    }

    /// The link rule: the whole trimmed string is one http(s) or mailto URL.
    public static func linkURL(fromText text: String) -> URL? {
        let trimmed = text.trimmed
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else { return nil }
        switch scheme {
        case "http", "https":
            guard let host = url.host(), !host.isEmpty else { return nil }
            return url
        case "mailto":
            return trimmed.count > "mailto:".count ? url : nil
        default:
            return nil
        }
    }

    /// Plain text of all pasteboard items that have one, joined with newlines.
    public static func plainText(in snapshot: PasteboardSnapshot) -> String? {
        joined(snapshot.items.compactMap(plainText(of:)))
    }

    /// Plain text of one pasteboard item (UTF-8 first, then UTF-16 variants).
    public static func plainText(of item: PasteboardSnapshot.Item) -> String? {
        if let data = item.data(for: PasteboardTypes.utf8PlainText) { return decodeUTF8(data) }
        if let data = item.data(for: PasteboardTypes.utf16ExternalPlainText) {
            return String(data: data, encoding: .utf16)
        }
        if let data = item.data(for: PasteboardTypes.utf16PlainText) {
            return String(data: data, encoding: .utf16LittleEndian)
        }
        if let data = item.data(for: PasteboardTypes.plainText) { return decodeUTF8(data) }
        return nil
    }

    /// Plain text extracted from RTF, RTFD or HTML of all items, for content without a plain-text type.
    public static func richPlainText(in snapshot: PasteboardSnapshot) -> String? {
        joined(snapshot.items.compactMap(richPlainText(of:)))
    }

    static func richPlainText(of item: PasteboardSnapshot.Item) -> String? {
        if let data = item.data(for: PasteboardTypes.rtf),
           let string = NSAttributedString(rtf: data, documentAttributes: nil)?.string, !string.isEmpty {
            return string
        }
        if let data = item.data(for: PasteboardTypes.rtfd),
           let string = NSAttributedString(rtfd: data, documentAttributes: nil)?.string, !string.isEmpty {
            return string
        }
        if let data = item.data(for: PasteboardTypes.html), let html = decodeUTF8(data) {
            let text = stripHTML(html)
            return text.isEmpty ? nil : text
        }
        return nil
    }

    /// Non-empty parts joined with newlines, nil when there are none.
    private static func joined(_ parts: [String]) -> String? {
        let parts = parts.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// Checksum body of an image copy: the image's sha256, or for several images one sha256 per item.
    /// A single image keeps the checksum it always had.
    static func imageChecksumBody(_ snapshot: PasteboardSnapshot, first: Data) -> String {
        let images = snapshot.items.compactMap { item -> Data? in
            let types = item.types
            let type = PasteboardTypes.preferredImageTypes.first(where: types.contains) ?? types.first(where: PasteboardTypes.isImageType)
            return type.flatMap(item.data(for:))
        }
        guard images.count > 1 else { return BlobStore.sha256Hex(first) }
        return images.map(BlobStore.sha256Hex).joined(separator: "\n")
    }

    /// File URLs from `public.file-url` of every item (file reference URLs resolved to paths),
    /// or from the legacy `NSFilenamesPboardType` list.
    public static func fileURLs(in snapshot: PasteboardSnapshot) -> [URL] {
        var urls: [URL] = []
        for item in snapshot.items {
            guard let data = item.data(for: PasteboardTypes.fileURL), let string = decodeUTF8(data) else { continue }
            let cleaned = string.trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
            guard let url = URL(string: cleaned), url.isFileURL else { continue }
            urls.append((url as NSURL).filePathURL ?? url)
        }
        if urls.isEmpty, let data = snapshot.firstData(for: PasteboardTypes.legacyFilenames),
           let paths = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] {
            urls = paths.map { URL(fileURLWithPath: $0) }
        }
        return urls
    }

    /// Non-file URL from `public.url`.
    static func urlFromURLType(in snapshot: PasteboardSnapshot) -> URL? {
        guard let data = snapshot.firstData(for: PasteboardTypes.url), let string = decodeUTF8(data)?.trimmed,
              let url = URL(string: string), !url.isFileURL, url.scheme != nil else { return nil }
        return url
    }

    /// Best image type present (PNG, TIFF, JPEG, HEIC, …, PDF).
    public static func preferredImageType(in snapshot: PasteboardSnapshot) -> String? {
        let types = snapshot.allTypes
        for type in PasteboardTypes.preferredImageTypes where types.contains(type) { return type }
        return types.first(where: PasteboardTypes.isImageType)
    }

    /// `#RRGGBB` of an archived NSColor (`com.apple.cocoa.pasteboard.color`).
    public static func colorHex(fromArchivedColor data: Data) -> String? {
        guard let color = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: data),
              let srgb = color.usingColorSpace(.sRGB) else { return nil }
        return RGB(red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent).hex
    }

    // MARK: Helpers

    private static func make(
        _ kind: ItemKind,
        text: String,
        isRichText: Bool = false,
        url: URL? = nil,
        linkTitle: String? = nil,
        colorHex: String? = nil,
        fileURLs: [URL] = [],
        imageType: String? = nil,
        checksumBody: String,
        checksumKind: String? = nil
    ) -> Classification {
        let digestInput = (checksumKind ?? kind.rawValue) + "\u{0}" + checksumBody
        let count = text.count
        return Classification(
            kind: kind,
            text: count > maxStoredTextLength ? String(text.prefix(maxStoredTextLength)) : text,
            charCount: count,
            isRichText: isRichText,
            url: url,
            linkTitle: linkTitle,
            colorHex: colorHex,
            fileURLs: fileURLs,
            imageType: imageType,
            checksum: BlobStore.sha256Hex(Data(digestInput.utf8))
        )
    }

    private static func rawDigest(_ snapshot: PasteboardSnapshot) -> String {
        var parts: [String] = []
        for item in snapshot.items {
            for rep in item.representations {
                parts.append(rep.type + ":" + BlobStore.sha256Hex(rep.data))
            }
        }
        return parts.joined(separator: "\n")
    }

    static func decodeUTF8(_ data: Data) -> String? {
        if let string = String(data: data, encoding: .utf8) { return string }
        let lossy = String(decoding: data, as: UTF8.self)
        return lossy.isEmpty ? nil : lossy
    }

    static func stripHTML(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "<(script|style)[^>]*>[\\s\\S]*?</\\1>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "<br\\s*/?>|</p>|</div>|</li>|</tr>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'"]
        for (entity, value) in entities { text = text.replacingOccurrences(of: entity, with: value) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension Character {
    var isASCIIHexDigit: Bool { isASCII && isHexDigit }
    var isASCIIHexLetter: Bool { isASCII && "abcdefABCDEF".contains(self) }
}
