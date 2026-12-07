import AblageCore
import SwiftUI

/// Search match highlighting in card text. The search controller decides the terms and the match rule
/// (`SearchText.matchRanges`: case and diacritics ignored, matches only at word starts, like the FTS prefix search).
/// When the first match lies further down, the text starts shortly before it ("…"), so the match is visible.
@MainActor
enum Highlighter {
    static let background = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.85, green: 0.65, blue: 0.0, alpha: 0.55)
            : NSColor(srgbRed: 1.0, green: 0.84, blue: 0.0, alpha: 0.5)
    })

    /// Marks every word-start occurrence of `terms` in `text`; starts the text near the first match if needed.
    static func highlight(_ text: AttributedString, terms: [String]) -> AttributedString {
        guard !terms.isEmpty else { return text }
        var result = text
        var plain = String(result.characters)
        if let start = SearchText.excerptStart(in: plain, terms: terms), start > plain.startIndex,
           let range = Range(start..<plain.endIndex, in: result) {
            result = AttributedString("…") + AttributedString(result[range])
            plain = String(result.characters)
        }
        for found in SearchText.matchRanges(of: terms, in: plain) {
            if let range = Range(found, in: result) {
                result[range].backgroundColor = background
            }
        }
        return result
    }

    static func highlight(_ text: String, terms: [String]) -> AttributedString {
        highlight(AttributedString(text), terms: terms)
    }

    /// Marks the matches in place, without moving the start (one-line texts such as file names).
    static func mark(_ text: String, terms: [String]) -> AttributedString {
        var result = AttributedString(text)
        for found in SearchText.matchRanges(of: terms, in: text) {
            if let range = Range(found, in: result) { result[range].backgroundColor = background }
        }
        return result
    }

    /// Card footer (`GermanFormat.footer`); during a search the file name of a single-file card shows its match.
    static func footer(for item: ClipItem, terms: [String]) -> AttributedString {
        let text = GermanFormat.footer(for: item)
        guard !terms.isEmpty, item.kind == .file, item.fileURLs.count == 1 else { return AttributedString(text) }
        return mark(text, terms: terms)
    }

    /// File names of a file card that match the search, for cards whose footer does not show them (several files,
    /// compact layout).
    static func matchingFileNames(of item: ClipItem, terms: [String], compact: Bool) -> [String] {
        guard !terms.isEmpty, item.kind == .file, compact || item.fileURLs.count > 1 else { return [] }
        return item.fileNames.filter { !SearchText.matchRanges(of: terms, in: $0).isEmpty }
    }

    /// Plain-text card preview: like `TextBody.preview`, but during a search it starts near the first match,
    /// also when that match lies beyond the usual preview length.
    static func preview(_ text: String, terms: [String]) -> String {
        guard !terms.isEmpty, let start = SearchText.excerptStart(in: text, terms: terms) else {
            return TextBody.preview(text)
        }
        return "…" + TextBody.preview(String(text[start...]))
    }
}
