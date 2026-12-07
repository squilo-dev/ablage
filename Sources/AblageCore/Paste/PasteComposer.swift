import AppKit

/// Builds the pasteboard content for one or several items (SPEC §5 "Pasting").
///
/// - One item: all its representations (or plain text only).
/// - Several items: text-like items (text, link, colour) are joined with newlines into one pasteboard item,
///   placed where the first text-like item is; images and files become separate pasteboard items.
/// - Plain text applies to text-like kinds only; images and files always keep their representations.
/// - Content of an unknown type is stored as text without any plain text. It is never replaced by an empty
///   string: it keeps its own types (also as plain text) and becomes a separate pasteboard item when several
///   items are pasted.
public enum PasteComposer {
    public struct Source: Sendable {
        public var item: ClipItem
        /// The item's stored content (`ItemStore.snapshot(of:)`).
        public var snapshot: PasteboardSnapshot
        /// Full plain text (`ItemStore.plainText(of:)`).
        public var plainText: String

        public init(item: ClipItem, snapshot: PasteboardSnapshot, plainText: String) {
            self.item = item
            self.snapshot = snapshot
            self.plainText = plainText
        }
    }

    public static func compose(_ sources: [Source], plainText: Bool) -> [PasteboardSnapshot.Item] {
        if sources.count == 1, let source = sources.first {
            if plainText && isText(source) {
                return [plainTextItem(source.plainText)]
            }
            return source.snapshot.items.isEmpty ? [plainTextItem(source.plainText)] : source.snapshot.items
        }

        var result: [PasteboardSnapshot.Item] = []
        var textIndex: Int?
        var textParts: [Source] = []
        for source in sources {
            if isText(source) {
                if textIndex == nil {
                    textIndex = result.count
                    result.append(PasteboardSnapshot.Item(representations: []))
                }
                textParts.append(source)
            } else {
                result.append(contentsOf: source.snapshot.items)
            }
        }
        if let textIndex {
            result[textIndex] = joinedTextItem(textParts, plainText: plainText)
        }
        return result
    }

    /// Text, links and colours that have a plain text. Unknown content (text kind, no plain text, but stored
    /// types) is not text.
    static func isText(_ source: Source) -> Bool {
        source.item.kind.isTextLike && !(source.plainText.isEmpty && !source.snapshot.items.isEmpty)
    }

    static func plainTextItem(_ text: String) -> PasteboardSnapshot.Item {
        PasteboardSnapshot.Item(representations: [.init(type: PasteboardTypes.utf8PlainText, data: Data(text.utf8))])
    }

    /// Joined plain text, plus joined RTF when at least one part is rich and plain text is not forced.
    static func joinedTextItem(_ parts: [Source], plainText: Bool) -> PasteboardSnapshot.Item {
        let joined = parts.map(\.plainText).joined(separator: "\n")
        var item = plainTextItem(joined)
        guard !plainText, parts.contains(where: { $0.item.isRichText }) else { return item }

        let combined = NSMutableAttributedString()
        for (index, part) in parts.enumerated() {
            if index > 0 { combined.append(NSAttributedString(string: "\n")) }
            if part.item.isRichText, let rtf = part.snapshot.firstData(for: PasteboardTypes.rtf),
               let attributed = NSAttributedString(rtf: rtf, documentAttributes: nil) {
                combined.append(attributed)
            } else {
                combined.append(NSAttributedString(string: part.plainText))
            }
        }
        let range = NSRange(location: 0, length: combined.length)
        if let rtf = combined.rtf(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            item.representations.insert(.init(type: PasteboardTypes.rtf, data: rtf), at: 0)
        }
        return item
    }
}
