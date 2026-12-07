import Foundation

/// Text rules shared by search, suggestions and match highlighting.
///
/// Matching follows the FTS5 index (`unicode61 remove_diacritics 2`): case and diacritics are ignored and a
/// term matches at the start of a word ("haupt" marks "Haupteingang", not "Behauptung").
public enum SearchText {
    /// Lower case without diacritics ("Müller" → "muller").
    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The words of a query, split at whitespace.
    public static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// True when the term can be searched (contains a letter or digit).
    public static func isSearchable(_ term: String) -> Bool {
        term.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }

    /// True when `index` starts a word in `text` (start of text or after a character that is not a letter or digit).
    public static func isWordStart(_ index: String.Index, in text: String) -> Bool {
        guard index > text.startIndex else { return true }
        let previous = text[text.index(before: index)]
        return !(previous.isLetter || previous.isNumber)
    }

    /// Ranges of `terms` in `text` that start at a word start. Sorted, overlaps merged.
    public static func matchRanges(of terms: [String], in text: String) -> [Range<String.Index>] {
        let cleaned = Set(terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter(isSearchable))
        guard !cleaned.isEmpty, !text.isEmpty else { return [] }
        var ranges: [Range<String.Index>] = []
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        for term in cleaned {
            var searchRange = text.startIndex..<text.endIndex
            while let found = text.range(of: term, options: options, range: searchRange) {
                if isWordStart(found.lowerBound, in: text) { ranges.append(found) }
                guard found.lowerBound < text.endIndex else { break }
                searchRange = text.index(after: found.lowerBound)..<text.endIndex
            }
        }
        return merged(ranges)
    }

    /// The first word-start match of any term (cheaper than `matchRanges` for long texts).
    public static func firstMatch(of terms: [String], in text: String) -> Range<String.Index>? {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        var best: Range<String.Index>?
        for term in Set(terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter(isSearchable)) {
            var searchRange = text.startIndex..<(best?.lowerBound ?? text.endIndex)
            while let found = text.range(of: term, options: options, range: searchRange) {
                if isWordStart(found.lowerBound, in: text) {
                    if best == nil || found.lowerBound < best!.lowerBound { best = found }
                    break
                }
                searchRange = text.index(after: found.lowerBound)..<searchRange.upperBound
            }
        }
        return best
    }

    /// Where a card preview should start so that the first match is visible: nil when the match is near the top
    /// (within `nearCharacters` and `nearLines`). Otherwise the start of the match's line, or a word start about
    /// `context` characters before the match when that line is long.
    public static func excerptStart(
        in text: String, terms: [String], nearCharacters: Int = 80, nearLines: Int = 2, context: Int = 30
    ) -> String.Index? {
        guard let first = firstMatch(of: terms, in: text)?.lowerBound else { return nil }
        let before = text[..<first]
        let lineBreaks = before.reduce(0) { $1.isNewline ? $0 + 1 : $0 }
        guard before.count > nearCharacters || lineBreaks > nearLines else { return nil }
        let lineStart = before.lastIndex(where: \.isNewline).map { text.index(after: $0) } ?? text.startIndex
        if text.distance(from: lineStart, to: first) <= context { return lineStart }
        var start = text.index(first, offsetBy: -context)
        while start < first, text[start].isWhitespace || !isWordStart(start, in: text) {
            start = text.index(after: start)
        }
        return start
    }

    /// A short excerpt around the first match (for image cards whose match is in the OCR text).
    /// Whitespace and line breaks are collapsed. Nil when nothing matches.
    public static func excerpt(of text: String, terms: [String], context: Int = 28) -> String? {
        let flat = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard let first = matchRanges(of: terms, in: flat).first else { return nil }
        let start = flat.index(first.lowerBound, offsetBy: -context, limitedBy: flat.startIndex) ?? flat.startIndex
        let end = flat.index(first.upperBound, offsetBy: context * 2, limitedBy: flat.endIndex) ?? flat.endIndex
        var excerpt = String(flat[start..<end]).trimmingCharacters(in: .whitespaces)
        if start > flat.startIndex { excerpt = "…" + excerpt }
        if end < flat.endIndex { excerpt += "…" }
        return excerpt
    }

    private static func merged(_ ranges: [Range<String.Index>]) -> [Range<String.Index>] {
        let sorted = ranges.sorted { $0.lowerBound < $1.lowerBound }
        var result: [Range<String.Index>] = []
        for range in sorted {
            if let last = result.last, range.lowerBound <= last.upperBound {
                result[result.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                result.append(range)
            }
        }
        return result
    }
}
