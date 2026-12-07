import AblageCore
import Foundation

/// German texts for cards: relative time and footer lines (SPEC §5).
public enum GermanFormat {
    static let locale = Locale(identifier: "de_DE")

    /// "Gerade eben", "vor 5 Min.", "vor 3 Std.", "Gestern", "12. Nov.", "12.11.2025".
    public static func relativeTime(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        relativeTime(date, now: now, calendar: calendar, short: false)
    }

    /// Compact cards, next to the title: "Jetzt", "5 Min.", "3 Std.", "Gestern", "12. Nov.", "12.11.25".
    public static func shortRelativeTime(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        relativeTime(date, now: now, calendar: calendar, short: true)
    }

    private static func relativeTime(_ date: Date, now: Date, calendar: Calendar, short: Bool) -> String {
        let seconds = now.timeIntervalSince(date)
        let prefix = short ? "" : "vor "
        if seconds < 60 { return short ? "Jetzt" : "Gerade eben" }
        if seconds < 3600 { return "\(prefix)\(Int(seconds / 60)) Min." }
        if calendar.isDate(date, inSameDayAs: now) { return "\(prefix)\(Int(seconds / 3600)) Std." }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Gestern"
        }
        var style = Date.FormatStyle(locale: locale, calendar: calendar)
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            style = style.day().month(.abbreviated)
        } else {
            style = style.day(.twoDigits).month(.twoDigits).year(short ? .twoDigits : .defaultDigits)
        }
        return date.formatted(style)
    }

    /// "1.234"
    public static func number(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// "1 Zeichen", "1.234 Zeichen"
    public static func characters(_ count: Int) -> String {
        "\(number(count)) Zeichen"
    }

    /// "48 KB", "1,2 MB"
    public static func bytes(_ count: Int) -> String {
        Int64(count).formatted(.byteCount(style: .file).locale(locale))
    }

    /// Host without "www.", or the scheme-specific part for mailto.
    public static func host(of url: URL) -> String {
        if url.scheme == "mailto" { return url.absoluteString.replacingOccurrences(of: "mailto:", with: "") }
        guard var host = url.host() else { return url.absoluteString }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    /// Footer line of a card.
    public static func footer(for item: ClipItem) -> String {
        switch item.kind {
        case .text:
            // Content of an unknown type (no text, card shows "Vorschau nicht verfügbar"): its size, not "0 Zeichen".
            if item.charCount == 0, !item.isRichText, item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return bytes(item.byteSize)
            }
            return characters(item.charCount)
        case .link:
            return item.url.map(host(of:)) ?? characters(item.charCount)
        case .image:
            guard let size = item.imageSize else { return "Bild" }
            return "\(number(size.width)) × \(number(size.height))"
        case .file:
            if item.fileURLs.count == 1, let name = item.fileNames.first { return name }
            return "\(item.fileURLs.count) Dateien"
        case .color:
            guard let hex = item.colorHex, let rgb = RGB(hex: hex) else { return "" }
            return "RGB \(rgb.rgbDescription)"
        }
    }

    /// "3 Einträge löschen?" / "Eintrag löschen?"
    public static func deleteQuestion(count: Int) -> String {
        count == 1 ? "Eintrag löschen?" : "\(number(count)) Einträge löschen?"
    }
}
