import Foundation

extension ItemStore {
    /// Sets the link title shown on a link card ("Link bearbeiten"). `nil` or blank removes it.
    /// Unlike `setLinkMetadata`, this can clear the title and does not touch the fetch state.
    public func setLinkTitle(_ title: String?, for id: ItemID) throws {
        let changed = try db.run(
            "UPDATE items SET link_title = ?, updated_at = ? WHERE id = ?",
            [.optional(title?.trimmed.nilIfEmpty), .date(now()), .text(id.uuidString)]
        )
        guard changed > 0 else { throw ItemStoreError.itemNotFound(id) }
        notify(.updated, [id])
    }
}

/// Input rules of the link editor.
public enum LinkInput {
    /// The URL typed into "Adresse": http(s) or mailto. A bare host such as `tum.de/studium` gets `https://`.
    public static func url(from text: String) -> URL? {
        let trimmed = text.trimmed
        if let url = ContentClassifier.linkURL(fromText: trimmed) { return url }
        guard !trimmed.isEmpty, !trimmed.contains("://"), !trimmed.lowercased().hasPrefix("mailto:"),
              !trimmed.contains(where: \.isWhitespace) else { return nil }
        let host = trimmed.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
        guard host.contains("."), !host.hasPrefix("."), !host.hasSuffix(".") else { return nil }
        return ContentClassifier.linkURL(fromText: "https://" + trimmed)
    }
}
