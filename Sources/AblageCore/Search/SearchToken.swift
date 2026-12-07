import Foundation

/// A filter token in the search field (SPEC §6): Typ, App, Pinboard or Datum.
///
/// Tokens of the same category combine with OR ("Link" or "Bild"), different categories with AND.
/// At most one date token is active.
public enum SearchToken: Hashable, Sendable {
    case kind(ItemKind)
    case app(bundleID: String, name: String)
    case pinboard(PinboardID, name: String)
    case date(DateFilter)

    public enum Category: String, Sendable, CaseIterable {
        case kind, app, pinboard, date

        /// Section and caption name: "Typ", "App", "Pinboard", "Datum".
        public var title: String {
            switch self {
            case .kind: "Typ"
            case .app: "App"
            case .pinboard: "Pinboard"
            case .date: "Datum"
            }
        }
    }

    public var category: Category {
        switch self {
        case .kind: .kind
        case .app: .app
        case .pinboard: .pinboard
        case .date: .date
        }
    }

    /// Text shown in the token.
    public var label: String {
        switch self {
        case .kind(let kind): kind.displayName
        case .app(_, let name): name
        case .pinboard(_, let name): name
        case .date(let date): date.label
        }
    }

    /// Identity independent of display names (a renamed app or pinboard is still the same filter).
    public var key: String {
        switch self {
        case .kind(let kind): "kind:\(kind.rawValue)"
        case .app(let bundleID, _): "app:\(bundleID)"
        case .pinboard(let id, _): "pinboard:\(id.uuidString)"
        case .date(let date): "date:\(date.rawValue)"
        }
    }
}

/// Date filters by German date words (SPEC §6). Weeks start on Monday.
public enum DateFilter: String, Hashable, Sendable, CaseIterable {
    case today, yesterday, thisWeek, lastWeek, thisMonth, lastMonth

    public var label: String {
        switch self {
        case .today: "Heute"
        case .yesterday: "Gestern"
        case .thisWeek: "Diese Woche"
        case .lastWeek: "Letzte Woche"
        case .thisMonth: "Dieser Monat"
        case .lastMonth: "Letzter Monat"
        }
    }

    /// Words that suggest this filter while typing (folded, German first, English after).
    public var aliases: [String] {
        switch self {
        case .today: ["heute", "today"]
        case .yesterday: ["gestern", "yesterday"]
        case .thisWeek: ["diese woche", "this week"]
        case .lastWeek: ["letzte woche", "vorige woche", "last week"]
        case .thisMonth: ["diesen monat", "dieser monat", "this month"]
        case .lastMonth: ["letzten monat", "letzter monat", "vorigen monat", "last month"]
        }
    }

    /// The calendar used for date filters: Gregorian, Monday first, current time zone.
    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        calendar.timeZone = .current
        return calendar
    }

    /// The covered time span relative to `now` (start inclusive, end exclusive).
    public func range(now: Date, calendar: Calendar = DateFilter.calendar) -> Range<Date> {
        func interval(_ component: Calendar.Component, of date: Date) -> Range<Date> {
            guard let interval = calendar.dateInterval(of: component, for: date) else { return date..<date }
            return interval.start..<interval.end
        }
        func shifted(_ component: Calendar.Component, by value: Int) -> Date {
            calendar.date(byAdding: component, value: value, to: now) ?? now
        }
        switch self {
        case .today: return interval(.day, of: now)
        case .yesterday: return interval(.day, of: shifted(.day, by: -1))
        case .thisWeek: return interval(.weekOfYear, of: now)
        case .lastWeek: return interval(.weekOfYear, of: shifted(.weekOfYear, by: -1))
        case .thisMonth: return interval(.month, of: now)
        case .lastMonth: return interval(.month, of: shifted(.month, by: -1))
        }
    }
}

extension ItemKind {
    /// Words that suggest this type while typing (folded): German and English, singular and plural.
    public var searchAliases: [String] {
        switch self {
        case .text: ["text", "texte"]
        case .link: ["link", "links", "url"]
        case .image: ["bild", "bilder", "image", "images", "foto", "fotos"]
        case .file: ["datei", "dateien", "file", "files"]
        case .color: ["farbe", "farben", "color", "colors", "colour"]
        }
    }
}

extension SearchQuery {
    /// Query from free text and tokens. Date tokens are resolved against `now`.
    public init(text: String, tokens: [SearchToken], now: Date = Date(), calendar: Calendar = DateFilter.calendar) {
        self.init(text: text)
        for token in tokens {
            switch token {
            case .kind(let kind): kinds.insert(kind)
            case .app(let bundleID, _): appBundleIDs.insert(bundleID)
            case .pinboard(let id, _): pinboardIDs.insert(id)
            case .date(let date): dateRange = date.range(now: now, calendar: calendar)
            }
        }
    }
}

extension Array where Element == SearchToken {
    /// Adds a token: replaces an existing date token, ignores a token that is already there.
    public mutating func add(_ token: SearchToken) {
        if contains(where: { $0.key == token.key }) { return }
        if token.category == .date { removeAll { $0.category == .date } }
        append(token)
    }

    /// Adds the token, or removes it when it is already there.
    public mutating func toggle(_ token: SearchToken) {
        if contains(where: { $0.key == token.key }) {
            removeAll { $0.key == token.key }
        } else {
            add(token)
        }
    }

    public func containsToken(_ token: SearchToken) -> Bool {
        contains { $0.key == token.key }
    }
}
