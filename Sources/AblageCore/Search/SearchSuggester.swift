import Foundation

/// A filter suggested while typing. Accepting it removes `fragment` from the field and adds `token`.
public struct SearchSuggestion: Hashable, Sendable {
    public var token: SearchToken
    /// The typed words the suggestion replaces (as typed).
    public var fragment: String
    /// The field text after accepting.
    public var remainingText: String
}

/// What filters can be suggested: apps that have items, and pinboards (types and date words are fixed).
public struct SuggestionSource: Sendable {
    public var apps: [SourceApp]
    public var pinboards: [Pinboard]

    public init(apps: [SourceApp] = [], pinboards: [Pinboard] = []) {
        self.apps = apps
        self.pinboards = pinboards
    }
}

/// Inline filter suggestions (SPEC §6): the last one to three typed words are matched at word starts against
/// type words (German and English), date words, pinboard names and app names. "chr" suggests Google Chrome,
/// "diese wo" Diese Woche. Nothing is suggested while the field ends with a space; then `completedToken` decides
/// whether the finished words become a token by themselves.
public enum SearchSuggester {
    public static let defaultLimit = 6
    /// Shortest fragment (letters and digits) that gets suggestions.
    static let minimumFragmentLength = 2
    /// Longest fragment in words ("letzten monat", "digital color meter").
    static let maximumFragmentWords = 3

    public static func suggestions(
        for text: String, tokens: [SearchToken], source: SuggestionSource, limit: Int = defaultLimit
    ) -> [SearchSuggestion] {
        guard let last = text.last, !last.isWhitespace else { return [] }
        let words = wordRanges(in: text)
        guard !words.isEmpty else { return [] }
        let entries = candidates(source: source).filter { !tokens.containsToken($0.token) }

        var best: [String: Match] = [:]
        for count in 1...min(maximumFragmentWords, words.count) {
            let start = words[words.count - count].lowerBound
            let typed = String(text[start...])
            let fragment = SearchText.fold(SearchText.words(typed).joined(separator: " "))
            guard fragment.filter({ $0.isLetter || $0.isNumber }).count >= minimumFragmentLength else { continue }
            for (order, entry) in entries.enumerated() {
                guard let quality = entry.aliases.compactMap({ quality(of: fragment, in: $0) }).min() else { continue }
                let match = Match(entry: entry, words: count, quality: quality, order: order, start: start)
                if let existing = best[entry.token.key], !match.isBetter(than: existing) { continue }
                best[entry.token.key] = match
            }
        }
        return best.values.sorted { $0.isBetter(than: $1) }.prefix(limit).map { match in
            let before = text[..<match.start].trimmingCharacters(in: .whitespaces)
            return SearchSuggestion(
                token: match.entry.token,
                fragment: String(text[match.start...]),
                remainingText: before.isEmpty ? "" : before + " "
            )
        }
    }

    /// Applies a suggestion: the fragment leaves the text, the token is added.
    public static func accept(_ suggestion: SearchSuggestion, text: inout String, tokens: inout [SearchToken]) {
        text = suggestion.remainingText
        tokens.add(suggestion.token)
    }

    /// The filter for the words just finished with a space ("mail link meeting" typed straight through gives App Mail
    /// and Typ Link). The last one to three words before the space must equal a type word, date word, pinboard name or
    /// app name exactly, and exactly one filter may fit. Nothing when the words could still go on to a longer name
    /// ("digital color" of "Digital Color Meter") or when that filter is already set.
    public static func completedToken(
        for text: String, tokens: [SearchToken], source: SuggestionSource
    ) -> SearchSuggestion? {
        guard let last = text.last, last.isWhitespace else { return nil }
        let words = wordRanges(in: text)
        guard !words.isEmpty else { return nil }
        let entries = candidates(source: source)
        let counts = Array(1...min(maximumFragmentWords, words.count))
        let fragments = counts.map { count in
            (start: words[words.count - count].lowerBound,
             folded: SearchText.fold(SearchText.words(String(text[words[words.count - count].lowerBound...])).joined(separator: " ")))
        }
        if fragments.contains(where: { fragment in
            entries.contains { $0.aliases.contains { $0.hasPrefix(fragment.folded + " ") } }
        }) { return nil }

        for fragment in fragments.reversed() {
            guard fragment.folded.filter({ $0.isLetter || $0.isNumber }).count >= minimumFragmentLength else { continue }
            let exact = entries.filter { $0.aliases.contains(fragment.folded) }
            let keys = Set(exact.map(\.token.key))
            if keys.count > 1 { return nil }
            guard let entry = exact.first else { continue }
            if tokens.containsToken(entry.token) { return nil }
            let before = text[..<fragment.start].trimmingCharacters(in: .whitespaces)
            return SearchSuggestion(
                token: entry.token,
                fragment: String(text[fragment.start...]),
                remainingText: before.isEmpty ? "" : before + " "
            )
        }
        return nil
    }

    // MARK: Matching

    /// 0: the whole alias, 1: start of the alias, 2: start of a later word in the alias.
    static func quality(of fragment: String, in alias: String) -> Int? {
        if alias == fragment { return 0 }
        if alias.hasPrefix(fragment) { return 1 }
        var searchRange = alias.startIndex..<alias.endIndex
        while let found = alias.range(of: fragment, range: searchRange) {
            if SearchText.isWordStart(found.lowerBound, in: alias) { return 2 }
            searchRange = alias.index(after: found.lowerBound)..<alias.endIndex
        }
        return nil
    }

    struct Entry {
        var token: SearchToken
        var aliases: [String]
        /// Category order for equal matches: type, date, pinboard, app.
        var rank: Int
    }

    struct Match {
        var entry: Entry
        var words: Int
        var quality: Int
        var order: Int
        var start: String.Index

        /// More typed words first, then better quality, then category, then shorter label.
        func isBetter(than other: Match) -> Bool {
            if words != other.words { return words > other.words }
            if quality != other.quality { return quality < other.quality }
            if entry.rank != other.entry.rank { return entry.rank < other.entry.rank }
            let lhs = entry.token.label, rhs = other.entry.token.label
            if lhs.count != rhs.count { return lhs.count < rhs.count }
            return order < other.order
        }
    }

    static func candidates(source: SuggestionSource) -> [Entry] {
        var entries: [Entry] = []
        for kind in ItemKind.allCases {
            entries.append(Entry(token: .kind(kind), aliases: unique(kind.searchAliases + [SearchText.fold(kind.displayName)]), rank: 0))
        }
        for date in DateFilter.allCases {
            entries.append(Entry(token: .date(date), aliases: unique(date.aliases + [SearchText.fold(date.label)]), rank: 1))
        }
        for board in source.pinboards {
            entries.append(Entry(token: .pinboard(board.id, name: board.name), aliases: [SearchText.fold(board.name)], rank: 2))
        }
        for app in source.apps where !app.name.isEmpty {
            entries.append(Entry(token: .app(bundleID: app.bundleID, name: app.name), aliases: [SearchText.fold(app.name)], rank: 3))
        }
        return entries
    }

    private static func unique(_ aliases: [String]) -> [String] {
        var seen = Set<String>()
        return aliases.filter { seen.insert($0).inserted }
    }

    /// Ranges of the whitespace-separated words of `text`.
    static func wordRanges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var start: String.Index?
        var index = text.startIndex
        while index < text.endIndex {
            if text[index].isWhitespace {
                if let wordStart = start { ranges.append(wordStart..<index) }
                start = nil
            } else if start == nil {
                start = index
            }
            index = text.index(after: index)
        }
        if let wordStart = start { ranges.append(wordStart..<text.endIndex) }
        return ranges
    }
}
