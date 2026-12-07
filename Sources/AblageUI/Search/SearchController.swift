import AblageCore
import AppKit
import Observation

/// One section of the filter browser.
public struct FilterSection: Identifiable, Sendable {
    public var category: SearchToken.Category
    public var tokens: [SearchToken]
    public var id: SearchToken.Category { category }
}

/// Search state of the panel (SPEC §6): free text, filter tokens, inline suggestions, filter browser, results.
///
/// The shell calls: `find()` (⌘F), `toggleFocus()` (Tab), `focusResults()` (↩ in the field), `leaveField()` (click on
/// a card), `handle(_:)` (↑, ↓, ⌫, ⌥Tab in the field), `beginTyping(_:)` (typing in the strip), `escape()`,
/// `reveal(_:)` (⌘G), `reset()` (panel hidden), `resultIDs()` and `highlightTerms(for:)`. Every change of the query
/// calls `panel?.searchDidChange()`.
@MainActor
@Observable
public final class SearchController {
    @ObservationIgnored public let context: AppContext
    @ObservationIgnored public weak var panel: PanelModel?
    @ObservationIgnored public let engine: SearchEngine

    /// Free text in the field.
    public var text: String = "" { didSet { if text != oldValue { textDidChange(from: oldValue) } } }
    /// Filter tokens in the field.
    public var tokens: [SearchToken] = [] { didSet { if tokens != oldValue { tokensDidChange() } } }
    /// The search field is open (shown expanded).
    public private(set) var isActive = false
    /// Keyboard focus is in the search field. `SearchFieldView` binds its focus state to this.
    public var isFieldFocused = false
    /// The filter browser is open.
    public var isFilterBrowserOpen = false {
        didSet { if isFilterBrowserOpen != oldValue { browserHighlight = nil } }
    }
    /// Suggestions for the words being typed (empty when none or dismissed with Esc).
    public private(set) var suggestions: [SearchSuggestion] = []
    /// The suggestion chosen with ↑/↓ (nil: none, ↩ goes to the results and Tab takes the first).
    public private(set) var suggestionIndex: Int?
    /// The filter browser entry chosen with ↑/↓ (token key).
    public private(set) var browserHighlight: String?
    /// The last search: ids and words to highlight.
    public private(set) var result = SearchResult()
    /// How many suggestions fit below the field (set by the overlay from the panel height).
    public var suggestionLimit = SearchSuggester.defaultLimit {
        didSet { if suggestionLimit != oldValue { updateSuggestions() } }
    }

    /// Set when the search takes the focus itself (typing in the strip, ⌘F, Tab): the field then puts the caret at
    /// the end instead of selecting all text. A click into the field keeps its caret position.
    @ObservationIgnored var wantsCaretAtEnd = false
    @ObservationIgnored private var suppressNotifications = false
    /// Text at the moment suggestions were dismissed with Esc; they stay hidden while the same word is typed on.
    @ObservationIgnored private var dismissedText: String?
    @ObservationIgnored private var sourceCache: (revision: Int, source: SuggestionSource)?
    /// The token a finished word just turned into; ⌫ right after turns it back into the typed words.
    @ObservationIgnored private var automaticToken: AutomaticToken?
    /// Words that ⌫ turned back from a token: typing the space again keeps them as text.
    @ObservationIgnored private var keptAsText: String?
    /// A finished word waiting to become a token (runs after the field's own text update, see `textDidChange`).
    @ObservationIgnored private var pendingWord: Task<Void, Never>?

    private struct AutomaticToken {
        var typedText: String
        var tokensBefore: [SearchToken]
        var textAfter: String
        var tokensAfter: [SearchToken]
    }

    public init(context: AppContext) {
        self.context = context
        engine = SearchEngine(store: context.store)
    }

    public var query: SearchQuery { SearchQuery(text: text, tokens: tokens, now: context.now()) }

    /// True when the strip shows results instead of the current list.
    public var showsResults: Bool { isActive && hasQuery }

    /// Tokens, or at least one searchable word (a lone "-" or "?" does not start a search).
    private var hasQuery: Bool {
        !tokens.isEmpty || SearchText.words(text).contains(where: SearchText.isSearchable)
    }

    /// True when the suggestion popup is visible.
    public var showsSuggestions: Bool { isActive && isFieldFocused && !isFilterBrowserOpen && !suggestions.isEmpty }

    public func resultIDs() -> [ItemID] {
        result = engine.run(query)
        return result.ids
    }

    /// Words to highlight on a card.
    public func highlightTerms(for item: ClipItem) -> [String] {
        showsResults ? result.highlightTerms : []
    }

    // MARK: Keys

    /// ⌘F: open the field; while searching (focus in the field or in the results) toggle the filter browser.
    public func find() {
        if isFilterBrowserOpen {
            isFilterBrowserOpen = false
            activate()
        } else if isActive {
            activate()
            isFilterBrowserOpen = true
        } else {
            activate()
        }
    }

    /// Tab: takes the first (or chosen) suggestion; in the filter browser the next section; otherwise
    /// field ↔ results. Returns false while an input method composes text (the key then belongs to the field).
    @discardableResult
    public func toggleFocus() -> Bool {
        if isFieldFocused && Self.isComposing { return false }
        if showsSuggestions {
            accept(suggestions[suggestionIndex ?? 0])
        } else if isFilterBrowserOpen {
            moveBrowserSection()
        } else if isActive && isFieldFocused {
            isFieldFocused = false
            panel?.focusStrip()
        } else {
            activate()
        }
        return true
    }

    /// ↩ in the field: takes the chosen suggestion or toggles the chosen filter; otherwise focus goes to the results.
    /// Returns false while an input method composes text.
    @discardableResult
    public func focusResults() -> Bool {
        if isFieldFocused && Self.isComposing { return false }
        if isFilterBrowserOpen, let key = browserHighlight, let token = filterEntries().first(where: { $0.key == key }) {
            toggle(token)
            return true
        }
        if showsSuggestions, let index = suggestionIndex {
            accept(suggestions[index])
            return true
        }
        leaveField()
        return true
    }

    /// Focus to the results without taking a chosen suggestion or filter entry (click on a card): the suggestion
    /// popup and the filter browser close.
    public func leaveField() {
        isFilterBrowserOpen = false
        suggestionIndex = nil
        isFieldFocused = false
        panel?.focusStrip()
    }

    /// ↑, ↓, ⌫ and ⌥Tab in the field. Returns false when the field should handle the key itself.
    public func handle(_ key: SearchKey) -> Bool {
        if Self.isComposing { return false }
        switch key {
        case .down:
            if isFilterBrowserOpen {
                moveBrowserHighlight(by: 1)
            } else if showsSuggestions {
                suggestionIndex = min((suggestionIndex ?? -1) + 1, suggestions.count - 1)
            } else {
                focusResults()
            }
            return true
        case .up:
            if isFilterBrowserOpen {
                moveBrowserHighlight(by: -1)
                return true
            }
            guard showsSuggestions, let index = suggestionIndex else { return false }
            suggestionIndex = index == 0 ? nil : index - 1
            return true
        case .deleteBackward:
            if revertAutomaticToken() { return true }
            guard text.isEmpty, !tokens.isEmpty else { return false }
            tokens.removeLast()
            return true
        case .backTab:
            if isFilterBrowserOpen {
                moveBrowserSection(by: -1)
            } else if isFieldFocused {
                leaveField()
            } else {
                activate()
            }
            return true
        }
    }

    /// Typing while the strip has focus starts a search with the typed text.
    public func beginTyping(_ characters: String) {
        if !isActive { isActive = true }
        text += characters
        wantsCaretAtEnd = true
        isFieldFocused = true
    }

    /// Esc. Returns true when the search handled it (otherwise the panel hides).
    public func escape() -> Bool {
        if isFilterBrowserOpen {
            isFilterBrowserOpen = false
            return true
        }
        if showsSuggestions {
            dismissedText = text
            suggestionIndex = nil
            suggestions = []
            return true
        }
        guard isActive else { return false }
        close()
        return true
    }

    /// True while an input method (pinyin, dead keys) has marked text in the focused field of the key window.
    static var isComposing: Bool {
        guard let app = NSApp, let window = app.windows.first(where: \.isKeyWindow),
              let editor = window.firstResponder as? NSTextView else { return false }
        return editor.hasMarkedText()
    }

    // MARK: Jump to the list

    /// ⌘G: jump to the list where the item lives.
    public func reveal(_ item: ClipItem) {
        guard let panel, let target = panel.homeList(of: item) else { return NSSound.beep() }
        reveal(item, in: target)
    }

    /// "Im Verlauf zeigen" / "In <Pinboard> zeigen".
    public func reveal(_ item: ClipItem, in list: ItemList) {
        close(reload: false)
        panel?.reveal(item.id, in: list)
    }

    // MARK: Tokens and suggestions

    /// Turns a suggestion into a token; the typed fragment leaves the field.
    public func accept(_ suggestion: SearchSuggestion) {
        var newText = text
        var newTokens = tokens
        SearchSuggester.accept(suggestion, text: &newText, tokens: &newTokens)
        withoutNotifying {
            text = newText
            tokens = newTokens
        }
        suggestionIndex = nil
        dismissedText = nil
        updateSuggestions()
        isFieldFocused = true
        queryDidChange()
    }

    public func remove(_ token: SearchToken) {
        tokens.removeAll { $0.key == token.key }
    }

    /// Adds or removes a filter (filter browser).
    public func toggle(_ token: SearchToken) {
        if !isActive { isActive = true }
        tokens.toggle(token)
        browserHighlight = token.key
    }

    public func isSelected(_ token: SearchToken) -> Bool {
        tokens.containsToken(token)
    }

    /// Removes every filter token (the text stays).
    public func clearFilters() {
        tokens = []
    }

    // MARK: Filter browser

    /// The filter button: opens the browser (and the search), or closes it.
    public func toggleFilterBrowser() {
        if isFilterBrowserOpen {
            isFilterBrowserOpen = false
        } else {
            activate()
            isFilterBrowserOpen = true
        }
    }

    /// Sections of the filter browser in Paste's order: Typ, App, Pinboard, Datum.
    public func filterSections() -> [FilterSection] {
        [
            FilterSection(category: .kind, tokens: ItemKind.allCases.map(SearchToken.kind)),
            FilterSection(category: .app, tokens: engine.filterApps().map { .app(bundleID: $0.bundleID, name: $0.name) }),
            FilterSection(category: .pinboard, tokens: context.store.pinboards.map { .pinboard($0.id, name: $0.name) }),
            FilterSection(category: .date, tokens: DateFilter.allCases.map(SearchToken.date)),
        ]
    }

    func filterEntries() -> [SearchToken] {
        filterSections().flatMap(\.tokens)
    }

    private func moveBrowserHighlight(by delta: Int) {
        let entries = filterEntries()
        guard !entries.isEmpty else { return }
        let current = browserHighlight.flatMap { key in entries.firstIndex { $0.key == key } }
        let next = current.map { min(max($0 + delta, 0), entries.count - 1) } ?? (delta > 0 ? 0 : entries.count - 1)
        browserHighlight = entries[next].key
    }

    /// Tab (⌥Tab) in the browser: first entry of the next (previous) non-empty section.
    private func moveBrowserSection(by delta: Int = 1) {
        let sections = filterSections().filter { !$0.tokens.isEmpty }
        guard !sections.isEmpty else { return }
        let current = browserHighlight.flatMap { key in sections.firstIndex { $0.tokens.contains { $0.key == key } } }
        let next = current.map { ($0 + delta + sections.count) % sections.count } ?? (delta > 0 ? 0 : sections.count - 1)
        browserHighlight = sections[next].tokens.first?.key
    }

    // MARK: Open and close

    /// Opens the field and focuses it.
    public func activate() {
        if !isActive { isActive = true }
        if !isFieldFocused { wantsCaretAtEnd = true }
        isFieldFocused = true
        updateSuggestions()
    }

    /// Clears and closes the search.
    public func close(reload: Bool = true) {
        let wasShowingResults = showsResults
        withoutNotifying {
            text = ""
            tokens = []
        }
        suggestions = []
        suggestionIndex = nil
        dismissedText = nil
        automaticToken = nil
        keptAsText = nil
        pendingWord?.cancel()
        pendingWord = nil
        isFilterBrowserOpen = false
        isFieldFocused = false
        isActive = false
        result = SearchResult()
        if reload && wasShowingResults { panel?.searchDidChange() }
    }

    /// Panel hidden: forget the search without reloading.
    public func reset() {
        close(reload: false)
    }

    // MARK: Private

    private func textDidChange(from oldValue: String) {
        if !suppressNotifications {
            automaticToken = nil
            if let kept = keptAsText, !text.hasPrefix(kept) { keptAsText = nil }
            scheduleFinishedWord(oldValue: oldValue)
        }
        if let dismissed = dismissedText, !(text.hasPrefix(dismissed) && !text.dropFirst(dismissed.count).contains(where: \.isWhitespace)) {
            dismissedText = nil
        }
        suggestionIndex = nil
        updateSuggestions()
        queryDidChange()
    }

    private func tokensDidChange() {
        if !suppressNotifications { automaticToken = nil }
        updateSuggestions()
        queryDidChange()
    }

    /// Typing a space after a word that names exactly one filter turns it into a token (SPEC §6), like accepting its
    /// suggestion. Only for a typed space at the end, not for pasted text, and not after Esc closed the suggestions
    /// for the word. The change waits for the next turn of the main actor: changed inside the field's own binding
    /// update, the SwiftUI field would keep showing the word.
    private func scheduleFinishedWord(oldValue: String) {
        guard let last = text.last, last.isWhitespace, let previous = oldValue.last, !previous.isWhitespace,
              text.count == oldValue.count + 1, text.hasPrefix(oldValue), oldValue != keptAsText, !Self.isComposing,
              !(dismissedText.map { oldValue.hasPrefix($0) } ?? false)   // suggestions closed with Esc: stays text
        else { return }
        let typed = text
        pendingWord = Task { @MainActor [weak self] in
            self?.finishWord(typed: typed, before: oldValue)
        }
    }

    /// Letters typed after the space before this turn came (fast typing) stay behind the token.
    private func finishWord(typed: String, before: String) {
        guard isActive, text.hasPrefix(typed),
              var match = SearchSuggester.completedToken(for: typed, tokens: tokens, source: suggestionSource())
        else { return }
        let typedOn = String(text.dropFirst(typed.count))
        match.remainingText += typedOn
        let tokensBefore = tokens
        accept(match)
        guard typedOn.isEmpty else { return }
        automaticToken = AutomaticToken(typedText: before, tokensBefore: tokensBefore, textAfter: text, tokensAfter: tokens)
    }

    /// Waits until a word finished with a space has become a token (tests).
    func typingSettled() async {
        await pendingWord?.value
    }

    /// ⌫ right after a word became a token: the token goes, the typed words come back as text.
    private func revertAutomaticToken() -> Bool {
        guard let automatic = automaticToken, text == automatic.textAfter, tokens == automatic.tokensAfter else { return false }
        automaticToken = nil
        keptAsText = automatic.typedText
        withoutNotifying {
            text = automatic.typedText
            tokens = automatic.tokensBefore
        }
        suggestionIndex = nil
        dismissedText = automatic.typedText
        updateSuggestions()
        queryDidChange()
        return true
    }

    private func updateSuggestions() {
        guard !suppressNotifications else { return }
        guard isActive, dismissedText == nil, suggestionLimit > 0 else {
            if !suggestions.isEmpty { suggestions = [] }
            suggestionIndex = nil
            return
        }
        let fresh = SearchSuggester.suggestions(for: text, tokens: tokens, source: suggestionSource(), limit: suggestionLimit)
        if fresh != suggestions { suggestions = fresh }
        if let index = suggestionIndex, index >= suggestions.count { suggestionIndex = nil }
    }

    /// Apps and pinboards for suggestions, cached until the store changes.
    private func suggestionSource() -> SuggestionSource {
        let revision = context.store.revision
        if let cache = sourceCache, cache.revision == revision { return cache.source }
        let source = SuggestionSource(apps: engine.filterApps(), pinboards: context.store.pinboards)
        sourceCache = (revision, source)
        return source
    }

    private func queryDidChange() {
        guard !suppressNotifications else { return }
        if !isActive, hasQuery { isActive = true }
        panel?.searchDidChange()
    }

    private func withoutNotifying(_ body: () -> Void) {
        suppressNotifications = true
        body()
        suppressNotifications = false
    }
}
