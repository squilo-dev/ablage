import AppKit
import SwiftUI
import Testing
@testable import AblageCore
@testable import AblageUI

@Suite("Suchfeld, Vorschläge, Filter-Browser")
@MainActor
struct SearchControllerTests {
    @MainActor
    private struct Fixture {
        var model: PanelModel
        var search: SearchController { model.search }
        var meetingLink: ItemID
        var mailText: ItemID
        var pinned: ItemID
        var board: Pinboard
        var dir: TempDir
    }

    private func makeFixture() async throws -> Fixture {
        let (context, dir) = try makeContext()
        let store = context.store
        let mail = SourceApp(bundleID: "com.apple.mail", name: "Mail")
        let board = try store.createPinboard(name: "Arbeit", color: .blue)
        let pinned = try await store.insert(textSnapshot("Meeting Notizen Arbeit"),
                                            options: InsertOptions(inHistory: false, pinboardID: board.id)).item
        let mailText = try await store.insert(textSnapshot("Meeting morgen um zehn"), options: InsertOptions(source: mail)).item
        let link = try await store.insert(textSnapshot("https://example.com/meeting-folien"), options: InsertOptions(source: mail)).item
        _ = try await store.insert(textSnapshot("Etwas anderes"))
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        return Fixture(model: model, meetingLink: link.id, mailText: mailText.id, pinned: pinned.id, board: board, dir: dir)
    }

    /// One typed character, as the field reports it; a finished word becomes a token right after.
    private func type(_ character: Character, into search: SearchController) async {
        search.text.append(character)
        await search.typingSettled()
    }

    private func textSnapshot(_ text: String) -> PasteboardSnapshot {
        PasteboardSnapshot(items: [.init(representations: [.init(type: PasteboardTypes.utf8PlainText, data: Data(text.utf8))])])
    }

    @Test func typingStartsSearchAcrossAllLists() async throws {
        let f = try await makeFixture()
        f.model.perform(.type("m"))
        #expect(f.search.isActive)
        #expect(f.search.isFieldFocused)
        f.search.text += "eeting"
        #expect(f.model.showsSearchResults)
        #expect(f.model.ids == [f.meetingLink, f.mailText, f.pinned], "history and pinboards, newest first")
        #expect(f.model.selection == [f.meetingLink], "first result selected")
        #expect(f.search.highlightTerms(for: try #require(f.model.item(f.meetingLink))) == ["meeting"])
        // ↩ moves to the results, Esc then clears the search.
        f.model.perform(.focusResults)
        #expect(!f.search.isFieldFocused)
        #expect(f.search.isActive)
        f.model.perform(.escape)
        #expect(!f.search.isActive)
        #expect(f.search.text.isEmpty)
        #expect(f.model.ids.count == 3, "back to the history")
        _ = f.dir
    }

    @Test func mailLinkMeetingBecomesTokens() async throws {
        let f = try await makeFixture()
        f.search.activate()
        f.search.text = "mail"
        #expect(f.search.showsSuggestions)
        #expect(f.search.suggestions.first?.token == .app(bundleID: "com.apple.mail", name: "Mail"))
        f.model.perform(.toggleSearchFocus)   // Tab takes the first suggestion
        #expect(f.search.tokens == [.app(bundleID: "com.apple.mail", name: "Mail")])
        #expect(f.search.text == "")
        #expect(f.search.isFieldFocused, "focus stays in the field")

        f.search.text = "link"
        #expect(f.search.suggestionIndex == nil)
        f.model.perform(.searchKey(.down))    // choose the first suggestion …
        #expect(f.search.suggestionIndex == 0)
        f.model.perform(.focusResults)        // … and take it with ↩
        #expect(f.search.tokens.last == .kind(.link))

        f.search.text += "meeting"
        #expect(f.search.query.kinds == [.link])
        #expect(f.search.query.appBundleIDs == ["com.apple.mail"])
        #expect(f.model.ids == [f.meetingLink])

        // ⌫ in the empty field removes the last token; with text it is normal editing.
        #expect(f.search.handle(.deleteBackward) == false)
        f.search.text = ""
        #expect(f.search.handle(.deleteBackward))
        #expect(f.search.tokens == [.app(bundleID: "com.apple.mail", name: "Mail")])
        f.search.remove(.app(bundleID: "com.apple.mail", name: "Mail"))
        #expect(f.search.tokens.isEmpty)
        #expect(!f.model.showsSearchResults)
        _ = f.dir
    }

    /// "mail link meeting" typed straight through, without Tab or ↩ (SPEC §6).
    @Test func typedMailLinkMeetingBecomesTokens() async throws {
        let f = try await makeFixture()
        f.model.perform(.type("m"))
        for character in "ail link meeting" { await type(character, into: f.search) }
        #expect(f.search.tokens == [.app(bundleID: "com.apple.mail", name: "Mail"), .kind(.link)])
        #expect(f.search.text == "meeting")
        #expect(f.model.ids == [f.meetingLink])
        _ = f.dir
    }

    /// Fast typing: letters that arrive after the space before the word turned into a token stay in the field.
    @Test func lettersTypedBeforeTheTokenStay() async throws {
        let f = try await makeFixture()
        f.search.activate()
        for character in "mail mee" { f.search.text.append(character) }
        await f.search.typingSettled()
        #expect(f.search.tokens == [.app(bundleID: "com.apple.mail", name: "Mail")])
        #expect(f.search.text == "mee")
        #expect(f.search.handle(.deleteBackward) == false, "⌫ deletes a letter, the token stays")
        _ = f.dir
    }

    /// ⌫ right after a word became a token turns it back into the word; it then stays text.
    @Test func backspaceTurnsAutomaticTokenBackIntoText() async throws {
        let f = try await makeFixture()
        f.search.activate()
        for character in "notizen link " { await type(character, into: f.search) }
        #expect(f.search.tokens == [.kind(.link)])
        #expect(f.search.text == "notizen ")
        #expect(f.search.handle(.deleteBackward))
        #expect(f.search.tokens.isEmpty)
        #expect(f.search.text == "notizen link")
        #expect(!f.search.showsSuggestions, "the word was just rejected as a filter")
        await type(" ", into: f.search)
        #expect(f.search.tokens.isEmpty, "the same word stays text")
        #expect(f.search.handle(.deleteBackward) == false, "normal deletion again")

        // A word typed later still becomes a token; ⌫ after more typing is normal deletion.
        for character in "mail x" { await type(character, into: f.search) }
        #expect(f.search.tokens == [.app(bundleID: "com.apple.mail", name: "Mail")])
        #expect(f.search.text == "notizen link x")
        #expect(f.search.handle(.deleteBackward) == false)

        // Pasted or set text is not turned into tokens.
        f.search.close()
        f.search.activate()
        f.search.text = "mail link meeting "
        await f.search.typingSettled()
        #expect(f.search.tokens.isEmpty)

        // Esc on the suggestions keeps the word as text.
        f.search.close()
        f.search.activate()
        for character in "mai" { await type(character, into: f.search) }
        f.model.perform(.escape)
        for character in "l " { await type(character, into: f.search) }
        #expect(f.search.tokens.isEmpty)
        #expect(f.search.text == "mail ")
        _ = f.dir
    }

    /// ⌘F while searching opens the filter browser, also when the results have the focus.
    @Test func findWhileSearchingOpensFilterBrowser() async throws {
        let f = try await makeFixture()
        f.search.beginTyping("meeting")
        f.model.perform(.focusResults)
        #expect(!f.search.isFieldFocused)
        f.model.perform(.find)
        #expect(f.search.isFilterBrowserOpen)
        #expect(f.search.isFieldFocused)
        f.model.perform(.find)
        #expect(!f.search.isFilterBrowserOpen)
        #expect(f.search.isFieldFocused)
        _ = f.dir
    }

    /// A click on a card closes the popup without taking the suggestion or filter entry chosen with ↓.
    @Test func cardClickDoesNotTakeChosenSuggestion() async throws {
        let f = try await makeFixture()
        f.search.activate()
        f.search.text = "mai"
        _ = f.search.handle(.down)
        #expect(f.search.suggestionIndex == 0)
        f.search.leaveField()
        #expect(f.search.tokens.isEmpty)
        #expect(f.search.text == "mai")
        #expect(!f.search.isFieldFocused)
        #expect(!f.search.showsSuggestions)

        f.model.perform(.find)   // search still active: ⌘F opens the browser
        #expect(f.search.isFilterBrowserOpen)
        _ = f.search.handle(.down)
        #expect(f.search.browserHighlight != nil)
        f.search.leaveField()
        #expect(f.search.tokens.isEmpty)
        #expect(!f.search.isFilterBrowserOpen)
        _ = f.dir
    }

    /// ⌥Tab (and ⇧Tab) go back through the sections of the filter browser and never type a tab.
    @Test func optionTabGoesBackThroughFilterBrowser() async throws {
        let f = try await makeFixture()
        f.model.perform(.find)
        f.model.perform(.find)
        #expect(f.model.perform(.searchKey(.backTab)))
        #expect(f.search.browserHighlight == SearchToken.date(.today).key, "from nothing to the last section")
        f.model.perform(.searchKey(.backTab))
        #expect(f.search.browserHighlight == SearchToken.pinboard(f.board.id, name: "Arbeit").key)
        f.model.perform(.toggleSearchFocus)
        #expect(f.search.browserHighlight == SearchToken.date(.today).key)
        f.model.perform(.searchKey(.backTab))
        f.model.perform(.searchKey(.backTab))
        f.model.perform(.searchKey(.backTab))
        #expect(f.search.browserHighlight == SearchToken.kind(.text).key)
        #expect(f.search.text.isEmpty)

        // Without the browser: field ↔ results like Tab, no suggestion taken.
        f.model.perform(.escape)
        f.search.text = "mai"
        #expect(f.search.showsSuggestions)
        f.model.perform(.searchKey(.backTab))
        #expect(!f.search.isFieldFocused)
        #expect(f.search.tokens.isEmpty)
        f.model.perform(.searchKey(.backTab))
        #expect(f.search.isFieldFocused)
        _ = f.dir
    }

    /// File names that match are highlighted: in the footer of a single file, below the icons of several files and
    /// on compact cards.
    @Test func fileNameMatchesAreHighlighted() async throws {
        let (context, dir) = try makeContext()
        let store = context.store
        let files = dir.url.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let urls = ["Notizen-A.txt", "Notizen-B.txt", "Plan.txt"].map { files.appendingPathComponent($0) }
        for url in urls { try Data("x".utf8).write(to: url) }
        let single = try await store.insert(SnapshotBuilder.files([urls[0]])).item
        let several = try await store.insert(SnapshotBuilder.files([urls[2], urls[1], urls[0]])).item
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        model.search.beginTyping("notiz")
        #expect(Set(model.ids) == [single.id, several.id])
        let terms = model.search.highlightTerms(for: single)

        func marked(_ text: AttributedString) -> [String] {
            text.runs.filter { $0[AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] != nil }
                .map { String(text[$0.range].characters) }
        }
        #expect(marked(Highlighter.footer(for: single, terms: terms)) == ["Notiz"])
        #expect(marked(Highlighter.footer(for: several, terms: terms)).isEmpty, "\"3 Dateien\" has no name")
        #expect(Highlighter.matchingFileNames(of: several, terms: terms, compact: false) == ["Notizen-B.txt", "Notizen-A.txt"])
        #expect(Highlighter.matchingFileNames(of: single, terms: terms, compact: false).isEmpty, "shown in the footer")
        #expect(Highlighter.matchingFileNames(of: single, terms: terms, compact: true) == ["Notizen-A.txt"], "no footer")
        #expect(Highlighter.footer(for: single, terms: []) == AttributedString("Notizen-A.txt"))
        _ = dir
    }

    @Test func suggestionKeys() async throws {
        let f = try await makeFixture()
        f.search.activate()
        f.search.text = "ar"   // Arbeit (Pinboard)
        #expect(f.search.suggestions.map(\.token.label) == ["Arbeit"])
        #expect(f.search.handle(.up) == false, "↑ without a chosen suggestion moves the caret")
        _ = f.search.handle(.down)
        _ = f.search.handle(.down)
        #expect(f.search.suggestionIndex == 0, "stays on the last row")
        _ = f.search.handle(.up)
        #expect(f.search.suggestionIndex == nil, "back to the field")
        // Esc hides the suggestions first, the next Esc clears the search.
        f.model.perform(.escape)
        #expect(!f.search.showsSuggestions)
        #expect(f.search.isActive)
        f.search.text += "b"
        #expect(!f.search.showsSuggestions, "dismissed while the same word is typed on")
        f.search.text += " ar"
        #expect(f.search.showsSuggestions, "a new word gets suggestions again")
        f.model.perform(.escape)
        f.model.perform(.escape)
        #expect(!f.search.isActive)
        // ↓ without suggestions goes to the results.
        f.search.activate()
        f.search.text = "meeting"
        #expect(!f.search.showsSuggestions)
        f.model.perform(.searchKey(.down))
        #expect(!f.search.isFieldFocused)
        _ = f.dir
    }

    @Test func filterBrowser() async throws {
        let f = try await makeFixture()
        // ⌘F opens the field, ⌘F again the filter browser.
        f.model.perform(.find)
        #expect(f.search.isActive && f.search.isFieldFocused && !f.search.isFilterBrowserOpen)
        f.model.perform(.find)
        #expect(f.search.isFilterBrowserOpen)

        let sections = f.search.filterSections()
        #expect(sections.map(\.category.title) == ["Typ", "App", "Pinboard", "Datum"])
        #expect(sections[1].tokens == [.app(bundleID: "com.apple.mail", name: "Mail")])
        #expect(sections[2].tokens == [.pinboard(f.board.id, name: "Arbeit")])
        #expect(sections[3].tokens.map(\.label) == ["Heute", "Gestern", "Diese Woche", "Letzte Woche", "Dieser Monat", "Letzter Monat"])

        // Keyboard: ↓ chooses Text, ↓ Link, ↩ toggles Link; Tab jumps to the App section.
        f.model.perform(.searchKey(.down))
        f.model.perform(.searchKey(.down))
        #expect(f.search.browserHighlight == SearchToken.kind(.link).key)
        f.model.perform(.focusResults)
        #expect(f.search.tokens == [.kind(.link)])
        #expect(f.search.isFilterBrowserOpen, "↩ toggles, the browser stays open")
        f.model.perform(.toggleSearchFocus)
        #expect(f.search.browserHighlight == SearchToken.app(bundleID: "com.apple.mail", name: "Mail").key)

        // Mouse: several pinboards/types combine, one date at a time.
        f.search.toggle(.kind(.text))
        f.search.toggle(.date(.today))
        f.search.toggle(.date(.thisWeek))
        #expect(f.search.tokens == [.kind(.link), .kind(.text), .date(.thisWeek)])
        #expect(f.model.ids.count == 4)
        f.search.toggle(.pinboard(f.board.id, name: "Arbeit"))
        #expect(f.model.ids == [f.pinned])
        f.search.clearFilters()
        #expect(f.search.tokens.isEmpty)

        f.model.perform(.escape)
        #expect(!f.search.isFilterBrowserOpen)
        #expect(f.search.isActive, "the first Esc only closes the browser")
        _ = f.dir
    }

    @Test func revealJumpsToTheList() async throws {
        let f = try await makeFixture()
        f.search.beginTyping("notizen")
        #expect(f.model.ids == [f.pinned])
        f.model.perform(.revealInList)   // ⌘G
        #expect(!f.search.isActive)
        #expect(f.model.list == .pinboard(f.board.id))
        #expect(f.model.selection == [f.pinned])

        f.search.beginTyping("zehn")
        let item = try #require(f.model.item(f.mailText))
        f.search.reveal(item, in: .history)   // "Im Verlauf zeigen"
        #expect(f.model.list == .history)
        #expect(f.model.selection == [f.mailText])
        _ = f.dir
    }

    @Test func typoToleranceAndHighlightTerms() async throws {
        let f = try await makeFixture()
        f.search.beginTyping("meetnig")
        #expect(f.model.ids.count == 3)
        #expect(f.search.result.isApproximate)
        let item = try #require(f.model.item(f.mailText))
        #expect(f.search.highlightTerms(for: item).contains("meeting"))
        f.search.text = "qqqqq"
        #expect(f.model.ids.isEmpty, "Nichts gefunden")
        _ = f.dir
    }

    @Test func punctuationAloneDoesNotSearch() async throws {
        let f = try await makeFixture()
        f.model.perform(.type("-"))
        #expect(f.search.isActive)
        #expect(!f.model.showsSearchResults)
        #expect(f.model.ids.count == 3)
        _ = f.dir
    }

    @Test func cardHighlightStartsNearTheMatch() {
        let long = String(repeating: "Zeile ohne Treffer\n", count: 8) + "Hier ist der Termin"
        let preview = Highlighter.preview(long, terms: ["termin"])
        #expect(preview == "…Hier ist der Termin")
        #expect(Highlighter.preview("Termin heute", terms: ["termin"]) == "Termin heute")
        #expect(Highlighter.preview(long, terms: []) == TextBody.preview(long))
        let marked = Highlighter.highlight(AttributedString(long), terms: ["termin"])
        #expect(String(marked.characters).hasPrefix("…Hier ist der"))
        let runs = marked.runs.filter { $0[AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] != nil }
        #expect(runs.count == 1)
    }

    /// The field grows with its tokens; the centred pinboard tabs must keep clear of it on both sides.
    @Test func tabsKeepClearOfTheWidenedField() async throws {
        let fixture = try await makeFixture()
        let search = fixture.search
        #expect(PinboardTabsView.reservedWidth(searchFieldWidth: SearchFieldView.width(for: search, compact: false)) == 630)
        search.activate()
        search.toggle(.kind(.link))
        search.toggle(.pinboard(fixture.board.id, name: "Arbeit"))
        search.toggle(.date(.thisWeek))
        for compact in [false, true] {
            let field = SearchFieldView.width(for: search, compact: compact)
            #expect(field > 300)
            #expect(PinboardTabsView.reservedWidth(searchFieldWidth: field) / 2 >= field + 15)
        }
        _ = fixture.dir
    }
}

@Suite("Suche: Leistung im Panel")
@MainActor
struct SearchPanelPerformanceTests {
    /// Typing in the field with 10 000 items: query, ids, first page of items and selection in under 100 ms.
    @Test func keystrokesWith10000Items() throws {
        let (context, dir) = try makeContext()
        let store = context.store
        let words = ["Angebot", "Rechnung", "Projekt", "Termin", "Lieferschein", "Meeting", "Bericht", "Kunde",
                     "München", "Freitag", "Budget", "Freigabe", "Wartung", "Entwurf", "Protokoll", "Zugang"]
        try store.db.transaction {
            for index in 0..<10_000 {
                let text = (0..<12).map { words[(index * 7 + $0 * 13) % words.count] }.joined(separator: " ") + " \(index)"
                let prepared = try store.preparer.prepareNow(PasteboardSnapshot(items: [
                    .init(representations: [.init(type: PasteboardTypes.utf8PlainText, data: Data(text.utf8))]),
                ]))
                _ = try store.insert(prepared, options: InsertOptions(
                    source: SourceApp(bundleID: index % 2 == 0 ? "com.apple.mail" : "com.apple.Safari", name: index % 2 == 0 ? "Mail" : "Safari"),
                    deduplicate: false
                ))
            }
        }
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        let search = model.search
        let clock = ContinuousClock()
        let steps: [(String, () -> Void)] = [
            ("first letter", { search.beginTyping("r") }),
            ("word", { search.text += "echnung" }),
            ("second word", { search.text += " mün" }),
            ("token", { search.toggle(.app(bundleID: "com.apple.mail", name: "Mail")) }),
            ("typo", { search.text = "rechnnug" }),
            ("no match", { search.text = "qqqqq" }),
            ("close", { search.close() }),
        ]
        for (name, step) in steps {
            let elapsed = clock.measure(step)
            print("panel search \(name): \(elapsed) → \(model.ids.count) ids")
            #expect(elapsed < TestTiming.limit(.milliseconds(100)), "\(name) took \(elapsed)")
        }
        _ = dir
    }
}

/// Opt-in check of the real SwiftUI search field (`ABLAGE_LIVE_WINDOW_TESTS=1`): the field sits in an offscreen window
/// that is never shown and never becomes key; text goes straight into its field editor (no key events). A word turned
/// into a token inside the field's own binding update would stay visible in the field, so the token comes one turn
/// later; this checks that the field then shows the rest, in both orders of SwiftUI update and token.
@Suite("Suchfeld: echtes Textfeld (live)",
       .enabled(if: ProcessInfo.processInfo.environment["ABLAGE_LIVE_WINDOW_TESTS"] == "1"))
@MainActor
struct SearchFieldLiveTests {
    private func textField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        for sub in view.subviews { if let found = textField(in: sub) { return found } }
        return nil
    }

    private func spin() {
        for _ in 0..<5 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    @Test func finishedWordsBecomeTokensInTheField() async throws {
        let (context, dir) = try makeContext()
        let mail = SourceApp(bundleID: "com.apple.mail", name: "Mail")
        let link = PasteboardSnapshot(items: [.init(representations: [
            .init(type: PasteboardTypes.utf8PlainText, data: Data("https://example.com/meeting".utf8)),
        ])])
        _ = try await context.store.insert(link, options: InsertOptions(source: mail))
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        model.search.activate()
        let host = NSHostingView(rootView: SearchFieldView(controller: model.search, compact: false))
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 600, height: 60),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        spin()
        let field = try #require(textField(in: host))
        #expect(window.makeFirstResponder(field))
        let editor = try #require(window.fieldEditor(false, for: field) as? NSTextView)
        func type(_ text: String, updateFirst: Bool) async {
            for character in text {
                editor.insertText(String(character), replacementRange: editor.selectedRange())
                if updateFirst { spin() }
                await model.search.typingSettled()
                spin()
            }
        }

        await type("mail link meet", updateFirst: false)
        #expect(model.search.tokens.map(\.label) == ["Mail", "Link"])
        #expect(editor.string == "meet")
        #expect(editor.selectedRange() == NSRange(location: 4, length: 0), "caret at the end")

        await type(" text ", updateFirst: true)
        #expect(model.search.tokens.map(\.label) == ["Mail", "Link", "Text"])
        #expect(editor.string == "meet ")

        #expect(model.perform(.searchKey(.deleteBackward)))
        spin()
        #expect(model.search.tokens.map(\.label) == ["Mail", "Link"])
        #expect(editor.string == "meet text")
        await type(" x", updateFirst: false)
        #expect(editor.string == "meet text x")
        #expect(model.search.text == "meet text x")

        // Fast typing: the letter after the space comes before the token; it stays in the field.
        await type(" bild", updateFirst: false)
        editor.insertText(" ", replacementRange: editor.selectedRange())
        editor.insertText("q", replacementRange: editor.selectedRange())
        await model.search.typingSettled()
        spin()
        #expect(model.search.tokens.map(\.label) == ["Mail", "Link", "Bild"])
        #expect(editor.string == "meet text x q")
        #expect(model.search.text == "meet text x q")
        _ = dir
    }
}
