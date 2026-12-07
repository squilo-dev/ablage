import Foundation

/// The order in which `PasteboardReader` loads the types of one pasteboard generation.
///
/// 1. Content requests: per item the types that decide what the copy is (own-write marker, file URL, colour,
///    text, URL, else the best image, rich text or UTF-16 text; all types for unknown content). These are
///    waited for as long as the pasteboard keeps the copy, so slow apps cannot make a copy disappear.
/// 2. Secondary requests: every other type, common types first across all items, then the rest item by item.
///    They share a short budget; a single slow type is skipped.
///
/// Derived text types (`PasteboardTypes.derivedTextTypes`) are left out when the item has UTF-8 text, and so is the
/// Universal Clipboard flag (its presence in the type list is enough).
struct PasteboardReadPlan: Sendable, Equatable {
    struct Request: Sendable, Equatable {
        var item: Int
        /// Position of the type in the item's type list.
        var position: Int
        var type: String
    }

    var requests: [Request]
    /// `requests[0..<contentCount]` are content requests.
    var contentCount: Int

    init(itemTypes: [[String]]) {
        var content: [Request] = []
        var secondary: [(Request, rank: Int)] = []
        for (item, types) in itemTypes.enumerated() {
            let available = Set(types)
            let wanted = Self.contentTypes(of: types)
            for (position, type) in types.enumerated() {
                if type == PasteboardTypes.remoteClipboard { continue }
                if available.contains(PasteboardTypes.utf8PlainText), PasteboardTypes.derivedTextTypes.contains(type) { continue }
                let request = Request(item: item, position: position, type: type)
                if wanted.contains(type) {
                    content.append(request)
                } else {
                    secondary.append((request, PasteboardTypes.readPriority.firstIndex(of: type) ?? Int.max))
                }
            }
        }
        // Common types type by type across all items, then the rest item by item (stable).
        let ordered = secondary.enumerated().sorted { a, b in
            a.element.rank != b.element.rank ? a.element.rank < b.element.rank : a.offset < b.offset
        }.map(\.element.0)
        requests = content + ordered
        contentCount = content.count
    }

    /// The types of one item that are needed to classify it and to paste its main content.
    static func contentTypes(of types: [String]) -> Set<String> {
        let available = Set(types)
        var wanted: Set<String> = []
        for type in [PasteboardTypes.marker, PasteboardTypes.fileURL, PasteboardTypes.color,
                     PasteboardTypes.utf8PlainText, PasteboardTypes.url, PasteboardTypes.urlName]
        where available.contains(type) {
            wanted.insert(type)
        }
        let hasMainText = available.contains(PasteboardTypes.fileURL) || available.contains(PasteboardTypes.utf8PlainText)
        if !hasMainText {
            if available.contains(PasteboardTypes.legacyFilenames) { wanted.insert(PasteboardTypes.legacyFilenames) }
            if let image = PasteboardTypes.preferredImageTypes.first(where: available.contains)
                ?? types.first(where: PasteboardTypes.isImageType) {
                wanted.insert(image)
            }
            if let rich = [PasteboardTypes.rtf, PasteboardTypes.rtfd, PasteboardTypes.html].first(where: available.contains) {
                wanted.insert(rich)
            }
            if let text = [PasteboardTypes.utf16ExternalPlainText, PasteboardTypes.utf16PlainText, PasteboardTypes.plainText]
                .first(where: available.contains) {
                wanted.insert(text)
            }
        }
        // Unknown content (only app-specific types): everything is content.
        if wanted.subtracting(PasteboardTypes.originFlags).isEmpty {
            wanted.formUnion(types.filter { !PasteboardTypes.originFlags.contains($0) })
        }
        return wanted
    }
}
