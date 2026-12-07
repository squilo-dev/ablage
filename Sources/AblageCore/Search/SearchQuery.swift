import Foundation

/// A search over all items (history and every pinboard, SPEC §6).
///
/// `text` is matched word by word (prefix match, all words must match) against title, text,
/// link title, URL, file names, app name and OCR text. Empty filter sets mean "no restriction".
public struct SearchQuery: Hashable, Sendable {
    public var text: String
    public var kinds: Set<ItemKind>
    public var appBundleIDs: Set<String>
    public var pinboardIDs: Set<PinboardID>
    /// Matched against `lastCopiedAt` (start inclusive, end exclusive).
    public var dateRange: Range<Date>?

    public init(
        text: String = "",
        kinds: Set<ItemKind> = [],
        appBundleIDs: Set<String> = [],
        pinboardIDs: Set<PinboardID> = [],
        dateRange: Range<Date>? = nil
    ) {
        self.text = text
        self.kinds = kinds
        self.appBundleIDs = appBundleIDs
        self.pinboardIDs = pinboardIDs
        self.dateRange = dateRange
    }

    /// True when the query restricts nothing.
    public var isEmpty: Bool {
        text.trimmed.isEmpty && kinds.isEmpty && appBundleIDs.isEmpty && pinboardIDs.isEmpty && dateRange == nil
    }

    /// The words of `text`.
    public var terms: [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }
}
