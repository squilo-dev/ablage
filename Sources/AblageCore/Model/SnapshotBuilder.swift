import AppKit
import UniformTypeIdentifiers

/// Builds pasteboard snapshots from edited or new content, for `ItemStore.insert` and
/// `ItemStore.replaceContent(of:with:)`. The result is classified like a real copy.
public enum SnapshotBuilder {
    /// Plain text.
    public static func text(_ string: String) -> PasteboardSnapshot {
        PasteboardSnapshot(items: [PasteboardSnapshot.Item(representations: [
            .init(type: PasteboardTypes.utf8PlainText, data: Data(string.utf8)),
        ])])
    }

    /// Rich text: RTF (RTFD when it has attachments) plus plain text.
    public static func richText(_ attributed: NSAttributedString) -> PasteboardSnapshot {
        let range = NSRange(location: 0, length: attributed.length)
        var reps: [PasteboardSnapshot.Representation] = []
        if attributed.containsAttachments(in: range),
           let rtfd = attributed.rtfd(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd]) {
            reps.append(.init(type: PasteboardTypes.rtfd, data: rtfd))
        }
        if let rtf = attributed.rtf(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            reps.append(.init(type: PasteboardTypes.rtf, data: rtf))
        }
        reps.append(.init(type: PasteboardTypes.utf8PlainText, data: Data(attributed.string.utf8)))
        return PasteboardSnapshot(items: [PasteboardSnapshot.Item(representations: reps)])
    }

    /// A link: `public.url`, `public.url-name` (if a title is given) and the URL as plain text.
    public static func link(_ url: URL, title: String? = nil) -> PasteboardSnapshot {
        var reps: [PasteboardSnapshot.Representation] = [
            .init(type: PasteboardTypes.url, data: Data(url.absoluteString.utf8)),
        ]
        if let title, !title.isEmpty {
            reps.append(.init(type: PasteboardTypes.urlName, data: Data(title.utf8)))
        }
        reps.append(.init(type: PasteboardTypes.utf8PlainText, data: Data(url.absoluteString.utf8)))
        return PasteboardSnapshot(items: [PasteboardSnapshot.Item(representations: reps)])
    }

    /// A colour: archived NSColor (for colour wells) plus `#RRGGBB` as plain text.
    public static func color(hex: String) -> PasteboardSnapshot? {
        guard let rgb = RGB(hex: hex) else { return nil }
        let color = NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        var reps: [PasteboardSnapshot.Representation] = []
        if let archived = try? NSKeyedArchiver.archivedData(withRootObject: color, requiringSecureCoding: true) {
            reps.append(.init(type: PasteboardTypes.color, data: archived))
        }
        reps.append(.init(type: PasteboardTypes.utf8PlainText, data: Data(rgb.hex.utf8)))
        return PasteboardSnapshot(items: [PasteboardSnapshot.Item(representations: reps)])
    }

    /// An image in the given format (e.g. `UTType.png`).
    public static func image(_ data: Data, type: UTType = .png) -> PasteboardSnapshot {
        PasteboardSnapshot(items: [PasteboardSnapshot.Item(representations: [
            .init(type: type.identifier, data: data),
        ])])
    }

    /// File URLs, one pasteboard item per file.
    public static func files(_ urls: [URL]) -> PasteboardSnapshot {
        PasteboardSnapshot(items: urls.map { url in
            PasteboardSnapshot.Item(representations: [
                .init(type: PasteboardTypes.fileURL, data: Data(url.absoluteString.utf8)),
                .init(type: PasteboardTypes.utf8PlainText, data: Data(url.path.utf8)),
            ])
        })
    }
}
