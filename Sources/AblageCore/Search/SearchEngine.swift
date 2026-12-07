import Foundation

/// The result of a search for the panel.
public struct SearchResult: Equatable, Sendable {
    /// All matches in display order (newest copy first).
    public var ids: [ItemID]
    /// Words to highlight on cards: the typed words, plus the index words a typo fallback matched.
    public var highlightTerms: [String]
    /// True when nothing matched exactly and similar words were used instead.
    public var isApproximate: Bool

    public init(ids: [ItemID] = [], highlightTerms: [String] = [], isApproximate: Bool = false) {
        self.ids = ids
        self.highlightTerms = highlightTerms
        self.isApproximate = isApproximate
    }
}

/// Search over history and all pinboards (SPEC §6): FTS5 prefix match per word over title, text, link title, URL,
/// file names, app name and OCR text; filters by type, app, pinboard and date; newest copy first; typo tolerance
/// when nothing matches exactly.
@MainActor
public final class SearchEngine {
    public let store: ItemStore
    private let typos: TypoTolerance

    public init(store: ItemStore) {
        self.store = store
        typos = TypoTolerance(store: store)
    }

    /// All matches with highlight terms. Falls back to similar words when the exact query finds nothing.
    public func run(_ query: SearchQuery) -> SearchResult {
        let words = query.terms.filter(SearchText.isSearchable)
        let exact = ids(matching: Self.matchExpression(for: query.text), query: query)
        guard exact.isEmpty, !words.isEmpty else {
            return SearchResult(ids: exact, highlightTerms: words)
        }
        var expressions: [String] = []
        var highlight = words
        var widened = false
        for word in words {
            let alternatives = typos.alternatives(for: word)
            widened = widened || !alternatives.isEmpty
            highlight += alternatives
            expressions.append(Self.termExpression(word, alternatives: alternatives))
        }
        guard widened else { return SearchResult(ids: [], highlightTerms: words) }
        // FTS5 needs an explicit AND between parenthesised groups.
        let approximate = ids(matching: expressions.joined(separator: " AND "), query: query)
        return SearchResult(ids: approximate, highlightTerms: highlight, isApproximate: !approximate.isEmpty)
    }

    /// Ids of all matches in display order (panel paging and select all). Includes the typo fallback.
    public func ids(_ query: SearchQuery) -> [ItemID] {
        run(query).ids
    }

    /// Exact matches as items, newest copy first (no typo fallback).
    public func search(_ query: SearchQuery, offset: Int = 0, limit: Int = 100) -> [ClipItem] {
        store.observeReads()
        let built = Self.sql(for: query, select: ItemRows.selectQualified)
        do {
            return try store.db.query(
                built.sql + Self.order + " LIMIT ? OFFSET ?",
                built.bindings + [.int(limit), .int(offset)], map: ItemRows.item(from:)
            ).compactMap { $0 }
        } catch {
            store.logError(error, "search")
            return []
        }
    }

    /// Number of exact matches.
    public func count(_ query: SearchQuery) -> Int {
        store.observeReads()
        let built = Self.sql(for: query, select: "COUNT(*)")
        return Int((try? store.db.scalarInt(built.sql, built.bindings)) ?? 0)
    }

    /// Apps that have items (for suggestions and the filter browser), named from the apps table when known.
    public func filterApps() -> [SourceApp] {
        store.sourceApps().map { app in
            guard let info = store.app(app.bundleID), !info.name.isEmpty else { return app }
            return SourceApp(bundleID: app.bundleID, name: info.name)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: SQL

    private func ids(matching match: String?, query: SearchQuery) -> [ItemID] {
        store.observeReads()
        let built = Self.sql(for: query, select: "items.id", match: match)
        do {
            return try store.db.query(built.sql + Self.order, built.bindings) {
                $0.string(0).flatMap(UUID.init(uuidString:))
            }.compactMap { $0 }
        } catch {
            store.logError(error, "search ids")
            return []
        }
    }

    static let order = " ORDER BY items.last_copied_at DESC, items.seq DESC"

    /// FTS5 MATCH expression: every word as a quoted prefix term (`"wor"*`), all required.
    /// Returns nil when there are no searchable words.
    public static func matchExpression(for text: String) -> String? {
        let terms = SearchText.words(text).compactMap { raw -> String? in
            let cleaned = raw.replacingOccurrences(of: "\"", with: "")
            // A term without letters or digits would make FTS5 fail ("*" alone); skip it.
            guard SearchText.isSearchable(cleaned) else { return nil }
            return "\"\(cleaned)\"*"
        }
        return terms.isEmpty ? nil : terms.joined(separator: " ")
    }

    /// `"word"*` or `("word"* OR "alternative" OR …)`.
    static func termExpression(_ word: String, alternatives: [String]) -> String {
        let prefix = "\"\(word.replacingOccurrences(of: "\"", with: ""))\"*"
        guard !alternatives.isEmpty else { return prefix }
        let quoted = alternatives.map { "\"\($0.replacingOccurrences(of: "\"", with: ""))\"" }
        return "(" + ([prefix] + quoted).joined(separator: " OR ") + ")"
    }

    static func sql(for query: SearchQuery, select: String) -> (sql: String, bindings: [SQLValue]) {
        sql(for: query, select: select, match: matchExpression(for: query.text))
    }

    static func sql(for query: SearchQuery, select: String, match: String?) -> (sql: String, bindings: [SQLValue]) {
        var conditions: [String] = ["(items.in_history = 1 OR items.pinboard_id IS NOT NULL)"]
        var bindings: [SQLValue] = []
        var from = "items"

        if let match {
            from = "items JOIN items_fts ON items_fts.rowid = items.seq"
            conditions.append("items_fts MATCH ?")
            bindings.append(.text(match))
        }
        if !query.kinds.isEmpty {
            let kinds = query.kinds.map(\.rawValue).sorted()
            conditions.append("items.kind IN (\(placeholders(kinds.count)))")
            bindings += kinds.map(SQLValue.text)
        }
        if !query.appBundleIDs.isEmpty {
            let ids = query.appBundleIDs.sorted()
            conditions.append("items.app_bundle_id IN (\(placeholders(ids.count)))")
            bindings += ids.map(SQLValue.text)
        }
        if !query.pinboardIDs.isEmpty {
            let ids = query.pinboardIDs.map(\.uuidString).sorted()
            conditions.append("items.pinboard_id IN (\(placeholders(ids.count)))")
            bindings += ids.map(SQLValue.text)
        }
        if let range = query.dateRange {
            conditions.append("items.last_copied_at >= ? AND items.last_copied_at < ?")
            bindings += [.date(range.lowerBound), .date(range.upperBound)]
        }
        let sql = "SELECT \(select) FROM \(from) WHERE " + conditions.joined(separator: " AND ")
        return (sql, bindings)
    }

    private static func placeholders(_ count: Int) -> String {
        Array(repeating: "?", count: count).joined(separator: ", ")
    }
}
