import Foundation

/// "Verlauf behalten" (SPEC §3, §8). Default: one month.
public enum RetentionPeriod: String, Sendable, Hashable, CaseIterable, Codable {
    case day
    case week
    case month
    case year
    case forever

    public static let `default`: RetentionPeriod = .month

    public var displayName: String {
        switch self {
        case .day: "1 Tag"
        case .week: "1 Woche"
        case .month: "1 Monat"
        case .year: "1 Jahr"
        case .forever: "Unbegrenzt"
        }
    }

    /// Items last copied before this date leave the history. Nil for `.forever`.
    public func cutoff(from now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch self {
        case .day: calendar.date(byAdding: .day, value: -1, to: now)
        case .week: calendar.date(byAdding: .day, value: -7, to: now)
        case .month: calendar.date(byAdding: .month, value: -1, to: now)
        case .year: calendar.date(byAdding: .year, value: -1, to: now)
        case .forever: nil
        }
    }

    /// True when switching from `self` to `other` keeps less history (UI asks for confirmation).
    public func isLonger(than other: RetentionPeriod) -> Bool {
        let order: [RetentionPeriod] = [.day, .week, .month, .year, .forever]
        return order.firstIndex(of: self)! > order.firstIndex(of: other)!
    }
}

/// "Einfügen": paste into the active app (direct paste, needs Accessibility) or only copy to the clipboard.
public enum PasteMode: String, Sendable, Hashable, CaseIterable, Codable {
    case activeApp
    case clipboard

    public var displayName: String {
        switch self {
        case .activeApp: "In aktive App"
        case .clipboard: "In die Zwischenablage"
        }
    }
}
