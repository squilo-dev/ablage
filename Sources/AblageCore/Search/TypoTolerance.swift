import Foundation

/// Typo tolerance for search (SPEC §6): when a query finds nothing, each typed word is widened to the words of
/// the search index that are at most one or two edits away (optimal string alignment distance: insert, delete,
/// substitute, swap neighbours). A typed word may also be the start of an index word with one typo
/// ("rechnug" → "rechnungsnummer").
///
/// The vocabulary comes from an `fts5vocab` table in the connection's temp schema (no schema change). It is read
/// per first letter when needed and cached until the store changes.
@MainActor
final class TypoTolerance {
    private let store: ItemStore
    private var loadedRevision: Int?
    /// Index words by their first character, loaded per character on demand (a typo in the first letter is only
    /// found as a swap of the first two letters; this keeps the lookup fast on large indexes).
    private var buckets: [UInt32: [Term]] = [:]
    private var cache: [String: [String]] = [:]
    private var vocabularyTableReady = false

    struct Term {
        var text: String
        var scalars: [UInt32]
        var documents: Int
    }

    /// Shortest typed word that gets typo tolerance.
    static let minimumLength = 4
    /// Most alternatives per typed word.
    static let alternativesPerWord = 10

    init(store: ItemStore) {
        self.store = store
    }

    /// Edits allowed for a whole word of this length.
    static func maximumDistance(forLength length: Int) -> Int {
        switch length {
        case ..<minimumLength: 0
        case ..<7: 1
        default: 2
        }
    }

    /// Index words similar to `word` (not including `word` itself), best first.
    func alternatives(for word: String) -> [String] {
        let folded = SearchText.fold(word)
        guard folded.count >= Self.minimumLength,
              folded.allSatisfy({ $0.isLetter || $0.isNumber }),
              !folded.allSatisfy(\.isNumber) else { return [] }
        invalidateIfStale()
        if let cached = cache[folded] { return cached }
        let query = folded.unicodeScalars.map(\.value)
        let wholeLimit = Self.maximumDistance(forLength: query.count)
        let prefixLimit = query.count >= 5 ? 1 : 0
        var matcher = DistanceMatcher(query: query)
        var found: [(term: Term, distance: Int)] = []
        func check(_ term: Term) {
            guard term.text != folded,
                  let distance = matcher.distance(to: term.scalars, wholeLimit: wholeLimit, prefixLimit: prefixLimit)
            else { return }
            found.append((term, distance))
        }
        for term in bucket(query[0]) { check(term) }
        if query[1] != query[0] {
            for term in bucket(query[1]) where term.scalars.count > 1 && term.scalars[1] == query[0] { check(term) }
        }
        found.sort { lhs, rhs in
            if lhs.distance != rhs.distance { return lhs.distance < rhs.distance }
            if lhs.term.documents != rhs.term.documents { return lhs.term.documents > rhs.term.documents }
            return lhs.term.text < rhs.term.text
        }
        let result = found.prefix(Self.alternativesPerWord).map(\.term.text)
        cache[folded] = result
        return result
    }

    private func invalidateIfStale() {
        let revision = store.revision
        guard loadedRevision != revision else { return }
        loadedRevision = revision
        buckets = [:]
        cache = [:]
    }

    /// Index words starting with `first` (3 to 40 characters, not only digits) with their document counts.
    private func bucket(_ first: UInt32) -> [Term] {
        if let bucket = buckets[first] { return bucket }
        guard let lower = Unicode.Scalar(first), let upper = Unicode.Scalar(first + 1) else { return [] }
        var terms: [Term] = []
        do {
            try prepareVocabularyTable()
            _ = try store.db.query(
                "SELECT term, doc FROM temp.ablage_fts_vocab WHERE term >= ? AND term < ? AND length(term) BETWEEN 3 AND 40",
                [.text(String(lower)), .text(String(upper))]
            ) { row in
                guard let text = row.string(0) else { return }
                let scalars = text.unicodeScalars.map(\.value)
                guard !scalars.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { return }
                terms.append(Term(text: text, scalars: scalars, documents: row.int(1)))
            }
        } catch {
            store.logError(error, "search vocabulary")
        }
        buckets[first] = terms
        return terms
    }

    private func prepareVocabularyTable() throws {
        guard !vocabularyTableReady else { return }
        try store.db.execute(
            "CREATE VIRTUAL TABLE IF NOT EXISTS temp.ablage_fts_vocab USING fts5vocab(main, 'items_fts', 'row')"
        )
        vocabularyTableReady = true
    }
}

/// Bounded optimal string alignment distance with early exit. Reuses its row buffers between calls.
struct DistanceMatcher {
    let query: [UInt32]
    private var previous2: [Int]
    private var previous: [Int]
    private var current: [Int]

    init(query: [UInt32]) {
        self.query = query
        previous2 = Array(repeating: 0, count: query.count + 1)
        previous = previous2
        current = previous2
    }

    /// Distance between the query and `term` if it is within `wholeLimit`, or between the query and a prefix of
    /// `term` if that is within `prefixLimit`. Nil otherwise.
    ///
    /// Rows run over the term, columns over the query: after row j, `row[m]` is the distance between the whole
    /// query and the first j characters of the term.
    mutating func distance(to term: [UInt32], wholeLimit: Int, prefixLimit: Int) -> Int? {
        let m = query.count
        let n = term.count
        guard m > 0, n > 0 else { return nil }
        let wholePossible = abs(n - m) <= wholeLimit
        let prefixPossible = prefixLimit > 0 && n >= m - prefixLimit
        guard wholePossible || prefixPossible else { return nil }
        let limit = max(wholePossible ? wholeLimit : 0, prefixPossible ? prefixLimit : 0)
        let rows = wholePossible ? n : min(n, m + prefixLimit)

        for i in 0...m { previous[i] = i }
        var best = Int.max
        var completed = true
        for j in 1...rows {
            current[0] = j
            var rowMinimum = j
            let t = term[j - 1]
            for i in 1...m {
                let cost = query[i - 1] == t ? 0 : 1
                var value = min(previous[i] + 1, current[i - 1] + 1, previous[i - 1] + cost)
                if i > 1, j > 1, query[i - 1] == term[j - 2], query[i - 2] == t {
                    value = min(value, previous2[i - 2] + 1)
                }
                current[i] = value
                if value < rowMinimum { rowMinimum = value }
            }
            if prefixPossible, j >= m - prefixLimit, j <= m + prefixLimit, current[m] <= prefixLimit {
                best = min(best, current[m])
            }
            // The row minimum never decreases, so no later row can come back under the limit.
            if rowMinimum > limit {
                completed = false
                break
            }
            swap(&previous2, &previous)
            swap(&previous, &current)
        }
        // After the last rotation the final row is in `previous`.
        if wholePossible, completed, previous[m] <= wholeLimit {
            best = min(best, previous[m])
        }
        return best == Int.max ? nil : best
    }
}
