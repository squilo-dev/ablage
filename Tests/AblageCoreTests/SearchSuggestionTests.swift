import Foundation
import Testing
@testable import AblageCore

@Suite("Suche: Vorschläge, Tokens, Datum, Trefferregeln")
@MainActor
struct SearchSuggestionTests {
    let arbeit = Pinboard(name: "Arbeit", color: .blue, sortOrder: 0)
    let privat = Pinboard(name: "Privat", color: .orange, sortOrder: 1)

    var source: SuggestionSource {
        SuggestionSource(
            apps: [
                SourceApp(bundleID: "com.apple.mail", name: "Mail"),
                SourceApp(bundleID: "com.google.Chrome", name: "Google Chrome"),
                SourceApp(bundleID: "com.apple.Terminal", name: "Terminal"),
                SourceApp(bundleID: "com.apple.DigitalColorMeter", name: "Digital Color Meter"),
                SourceApp(bundleID: "com.linkedin.app", name: "LinkedIn"),
            ],
            pinboards: [arbeit, privat]
        )
    }

    func suggest(_ text: String, tokens: [SearchToken] = []) -> [SearchSuggestion] {
        SearchSuggester.suggestions(for: text, tokens: tokens, source: source)
    }

    /// Types `words` one by one and accepts the first suggestion where there is one (Tab).
    func typeAndAccept(_ words: [String]) -> (String, [SearchToken]) {
        var text = ""
        var tokens: [SearchToken] = []
        for word in words {
            text += word
            if let first = suggest(text, tokens: tokens).first {
                SearchSuggester.accept(first, text: &text, tokens: &tokens)
            } else {
                text += " "
            }
        }
        return (text.trimmingCharacters(in: .whitespaces), tokens)
    }

    @Test func mailLinkMeeting() {
        let (text, tokens) = typeAndAccept(["mail", "link", "meeting"])
        #expect(tokens == [.app(bundleID: "com.apple.mail", name: "Mail"), .kind(.link)])
        #expect(text == "meeting")
        let query = SearchQuery(text: text, tokens: tokens)
        #expect(query.kinds == [.link])
        #expect(query.appBundleIDs == ["com.apple.mail"])
        #expect(query.terms == ["meeting"])
    }

    /// Typed straight through: each word finished with a space that names exactly one filter becomes a token.
    @Test func mailLinkMeetingTypedStraight() {
        var text = ""
        var tokens: [SearchToken] = []
        for character in "mail link meeting" {
            text.append(character)
            if let finished = SearchSuggester.completedToken(for: text, tokens: tokens, source: source) {
                SearchSuggester.accept(finished, text: &text, tokens: &tokens)
            }
        }
        #expect(tokens == [.app(bundleID: "com.apple.mail", name: "Mail"), .kind(.link)])
        #expect(text == "meeting")
    }

    @Test func finishedWordsThatBecomeTokens() {
        func complete(_ text: String, tokens: [SearchToken] = []) -> SearchSuggestion? {
            SearchSuggester.completedToken(for: text, tokens: tokens, source: source)
        }
        #expect(complete("mail ")?.token == .app(bundleID: "com.apple.mail", name: "Mail"))
        #expect(complete("mail ")?.remainingText == "")
        let link = complete("rechnung link ")
        #expect(link?.token == .kind(.link))
        #expect(link?.fragment == "link ")
        #expect(link?.remainingText == "rechnung ")
        #expect(complete("Bilder ")?.token == .kind(.image), "case and plural")
        #expect(complete("heute ")?.token == .date(.today))
        #expect(complete("letzte woche ")?.token == .date(.lastWeek), "two words")
        #expect(complete("arbeit ")?.token == .pinboard(arbeit.id, name: "Arbeit"))
        #expect(complete("digital color meter ")?.token.label == "Digital Color Meter", "three words")
        #expect(complete("rechnung color ")?.token == .kind(.color))
    }

    @Test func wordsThatStayText() {
        func complete(_ text: String, tokens: [SearchToken] = []) -> SearchSuggestion? {
            SearchSuggester.completedToken(for: text, tokens: tokens, source: source)
        }
        #expect(complete("mail") == nil, "word not finished")
        #expect(complete("") == nil)
        #expect(complete("  ") == nil)
        #expect(complete("mai ") == nil, "only whole names")
        #expect(complete("mailing ") == nil)
        #expect(complete("meeting ") == nil)
        #expect(complete("goo ") == nil)
        #expect(complete("digital color ") == nil, "may still become Digital Color Meter")
        #expect(complete("diese ") == nil, "may still become Diese Woche")
        let mail = SearchToken.app(bundleID: "com.apple.mail", name: "Mail")
        #expect(complete("mail ", tokens: [mail]) == nil, "already set")
        // One word, two filters: Typ Bild and App Fotos.
        let photos = SuggestionSource(apps: [SourceApp(bundleID: "com.apple.Photos", name: "Fotos")])
        #expect(SearchSuggester.completedToken(for: "fotos ", tokens: [], source: photos) == nil)
        #expect(SearchSuggester.completedToken(for: "foto ", tokens: [], source: photos)?.token == .kind(.image))
    }

    @Test func appNamesAtWordStarts() {
        #expect(suggest("chr").map(\.token) == [.app(bundleID: "com.google.Chrome", name: "Google Chrome")])
        #expect(suggest("goo").first?.token.label == "Google Chrome")
        #expect(suggest("google chr").first?.remainingText == "", "two typed words replaced by one token")
        #expect(suggest("color").map(\.token.label) == ["Farbe", "Digital Color Meter"], "type first, then app")
        #expect(suggest("rome").isEmpty, "inside a word is no word start")
        #expect(suggest("ail").isEmpty)
    }

    @Test func typeWordsGermanAndEnglish() {
        let cases: [(String, ItemKind)] = [
            ("text", .text), ("link", .link), ("bild", .image), ("image", .image), ("bilder", .image),
            ("datei", .file), ("file", .file), ("dateien", .file), ("farbe", .color), ("color", .color),
            ("Bild", .image), ("BILD", .image),
        ]
        for (word, kind) in cases {
            #expect(suggest(word).first?.token == .kind(kind), "\(word)")
        }
        #expect(suggest("li").map(\.token.label) == ["Link", "LinkedIn"])
    }

    @Test func dateWords() {
        #expect(suggest("heute").first?.token == .date(.today))
        #expect(suggest("gest").first?.token == .date(.yesterday))
        #expect(suggest("today").first?.token == .date(.today))
        let week = suggest("rechnung diese wo")
        #expect(week.first?.token == .date(.thisWeek))
        #expect(week.first?.remainingText == "rechnung ")
        #expect(week.first?.fragment == "diese wo")
        #expect(suggest("letzte woche").first?.token == .date(.lastWeek))
        #expect(suggest("letzten monat").first?.token == .date(.lastMonth))
        #expect(suggest("diesen monat").first?.token == .date(.thisMonth))
        #expect(suggest("monat").map(\.token).contains(.date(.thisMonth)), "word start inside the phrase")
    }

    @Test func pinboardNames() {
        #expect(suggest("arb").first?.token == .pinboard(arbeit.id, name: "Arbeit"))
        #expect(suggest("priv").first?.token == .pinboard(privat.id, name: "Privat"))
    }

    @Test func whenNothingIsSuggested() {
        #expect(suggest("").isEmpty)
        #expect(suggest("m").isEmpty, "one letter is too short")
        #expect(suggest("mail ").isEmpty, "a finished word gets no suggestion")
        #expect(suggest("zzz").isEmpty)
        let mail = SearchToken.app(bundleID: "com.apple.mail", name: "Mail")
        #expect(suggest("mail", tokens: [mail]).isEmpty, "active tokens are not suggested again")
        #expect(SearchSuggester.suggestions(for: "te", tokens: [], source: source, limit: 1).count == 1)
    }

    @Test func tokenListRules() {
        var tokens: [SearchToken] = [.kind(.link)]
        tokens.add(.kind(.link))
        #expect(tokens == [.kind(.link)])
        tokens.add(.date(.today))
        tokens.add(.date(.lastWeek))
        #expect(tokens == [.kind(.link), .date(.lastWeek)], "one date at a time")
        tokens.add(.kind(.image))
        tokens.toggle(.kind(.link))
        #expect(tokens == [.date(.lastWeek), .kind(.image)])
        // Renamed apps and pinboards are still the same filter.
        tokens.add(.pinboard(arbeit.id, name: "Arbeit"))
        #expect(tokens.containsToken(.pinboard(arbeit.id, name: "Projekt")))
    }

    @Test func dateRanges() throws {
        var calendar = DateFilter.calendar
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
        }
        let now = date(2026, 12, 9, 15)   // Wednesday
        #expect(DateFilter.today.range(now: now, calendar: calendar) == date(2026, 12, 9)..<date(2026, 12, 10))
        #expect(DateFilter.yesterday.range(now: now, calendar: calendar) == date(2026, 12, 8)..<date(2026, 12, 9))
        #expect(DateFilter.thisWeek.range(now: now, calendar: calendar) == date(2026, 12, 7)..<date(2026, 12, 14))
        #expect(DateFilter.lastWeek.range(now: now, calendar: calendar) == date(2026, 11, 30)..<date(2026, 12, 7))
        #expect(DateFilter.thisMonth.range(now: now, calendar: calendar) == date(2026, 12, 1)..<date(2027, 1, 1))
        #expect(DateFilter.lastMonth.range(now: now, calendar: calendar) == date(2026, 11, 1)..<date(2026, 12, 1))
        let sunday = date(2026, 12, 13, 22)
        #expect(DateFilter.thisWeek.range(now: sunday, calendar: calendar).lowerBound == date(2026, 12, 7), "Sunday ends the week")
        let query = SearchQuery(text: "", tokens: [.date(.today)], now: now, calendar: calendar)
        #expect(query.dateRange == date(2026, 12, 9)..<date(2026, 12, 10))
    }

    @Test func matchRulesForHighlighting() {
        let text = "Herr Müller aus der Haupt-Straße, Behauptung"
        func marked(_ terms: [String]) -> [String] {
            SearchText.matchRanges(of: terms, in: text).map { String(text[$0]) }
        }
        #expect(marked(["muller"]) == ["Müller"])
        #expect(marked(["haupt"]) == ["Haupt"], "only at word starts, not inside Behauptung")
        #expect(marked(["str"]) == ["Str"])
        #expect(marked(["au"]) == ["au"], "aus")
        #expect(marked(["", " ", "-"]).isEmpty)
        #expect(marked(["haupt", "haupt-straße"]) == ["Haupt-Straße"], "overlaps merged")
        #expect(SearchText.fold("Müller ÄÖÜ") == "muller aou")
    }

    @Test func excerptsAroundMatches() throws {
        let long = String(repeating: "Einleitung ohne Treffer. ", count: 10) + "Hier steht die Rechnung 42."
        let start = try #require(SearchText.excerptStart(in: long, terms: ["rechnung"]))
        #expect(long[start...].hasPrefix("ohne Treffer. Hier steht die Rechnung"), "word start about 30 characters before")
        #expect(SearchText.excerptStart(in: "Kurz: Rechnung", terms: ["rechnung"]) == nil, "near the top stays")
        let lines = "a\nb\nc\nd\nRechnung"
        let lineStart = try #require(SearchText.excerptStart(in: lines, terms: ["rechnung"]))
        #expect(lines[lineStart...] == "Rechnung")
        #expect(SearchText.excerpt(of: "Umsatz\nQ4  Nord", terms: ["nord"]) == "Umsatz Q4 Nord")
        #expect(SearchText.excerpt(of: "Umsatz", terms: ["west"]) == nil)
    }
}
