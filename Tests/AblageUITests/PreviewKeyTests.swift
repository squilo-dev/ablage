import AppKit
import Carbon.HIToolbox
import Testing
import WebKit
@testable import AblageCore
@testable import AblageUI

/// Keys typed in the preview window after a click into it (text selection and fields of a web page).
@Suite("Vorschau: Tasten im Vorschaufenster")
@MainActor
struct PreviewKeyTests {
    private func action(_ code: Int, _ chars: String, _ mods: NSEvent.ModifierFlags = [],
                        _ focus: PreviewFocus.Kind, composing: Bool = false) -> PreviewKeyAction {
        PreviewKeyAction.of(keyCode: UInt16(code), modifiers: mods, characters: chars, focus: focus, composing: composing)
    }

    private func key(_ code: Int, _ chars: String, _ mods: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0,
                         context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false,
                         keyCode: UInt16(code))!
    }

    @Test func webPageSelectionKeepsCopyAndSelectAll() {
        let page = PreviewFocus.Kind.webPage(editable: false)
        #expect(action(kVK_ANSI_C, "c", .command, page) == .copy)
        #expect(action(kVK_ANSI_A, "a", .command, page) == .selectAll)
        // Everything else still drives the panel: Space closes, arrows move, letters search, ⌘⇧C is no copy.
        #expect(action(kVK_Space, " ", [], page) == .panel)
        #expect(action(kVK_RightArrow, "\u{F703}", [.function, .numericPad], page) == .panel)
        #expect(action(kVK_ANSI_X, "x", [], page) == .panel)
        #expect(action(kVK_ANSI_C, "c", [.command, .shift], page) == .panel)
        #expect(action(kVK_Escape, "\u{1B}", [], page) == .panel)
    }

    @Test func webPageFieldKeepsEveryKeyButEscape() {
        let field = PreviewFocus.Kind.webPage(editable: true)
        #expect(action(kVK_ANSI_X, "x", [], field) == .keep)
        #expect(action(kVK_Space, " ", [], field) == .keep)
        #expect(action(kVK_LeftArrow, "\u{F702}", [.function, .numericPad], field) == .keep)
        #expect(action(kVK_Return, "\r", [], field) == .keep)
        #expect(action(kVK_ANSI_C, "c", .command, field) == .keep)
        #expect(action(kVK_ANSI_V, "v", .command, field) == .keep)
        #expect(action(kVK_Delete, "\u{7F}", [], field) == .keep)
        #expect(action(kVK_Escape, "\u{1B}", [], field) == .panel)
        #expect(action(kVK_Escape, "\u{1B}", [], field, composing: true) == .keep, "Esc ends the composition first")
    }

    @Test func textViewAndOtherFocusAsBefore() {
        #expect(action(kVK_ANSI_C, "c", .command, .text) == .copy)
        #expect(action(kVK_ANSI_A, "a", .command, .text) == .selectAll)
        #expect(action(kVK_ANSI_X, "x", [], .text) == .panel)
        #expect(action(kVK_ANSI_C, "c", .command, .other) == .panel)
    }

    @Test func focusedKeysReachThePanelOrStayOnThePage() async throws {
        let (context, dir) = try makeContext()
        _ = try insertTexts(["eins", "zwei"], into: context.store)
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        model.togglePreview()
        let preview = model.preview

        // A field of the page has focus: letters stay on the page, no panel search.
        #expect(!preview.handleFocusedKey(key(kVK_ANSI_H, "h"), focus: PreviewFocus(kind: .webPage(editable: true))))
        #expect(!model.search.isActive)
        #expect(preview.isVisible)

        // Page without a field focus: letters start the panel search, Space closes the preview.
        #expect(preview.handleFocusedKey(key(kVK_ANSI_H, "h"), focus: PreviewFocus(kind: .webPage(editable: false))))
        #expect(model.search.isActive && model.search.text == "h")
        #expect(preview.handleFocusedKey(key(kVK_Escape, "\u{1B}"), focus: PreviewFocus(kind: .webPage(editable: true))))
        #expect(!preview.isVisible)
        _ = dir
    }

    /// The focus of a real web view: a page with a focused field reports `editable`.
    @Test func detectsFocusedFieldOfARealWebPage() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 320, height: 200), configuration: configuration)
        window.contentView = webView
        defer { window.contentView = nil }
        webView.loadHTMLString("<p>Ein Satz.</p><input id=f>", baseURL: nil)
        for _ in 0..<200 where webView.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        #expect(window.makeFirstResponder(webView))
        #expect(PreviewFocus(responder: window.firstResponder).kind == .webPage(editable: false))

        _ = try? await webView.evaluateJavaScript("document.getElementById('f').focus(); true")
        for _ in 0..<150 where webView.inputContext == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(PreviewFocus(responder: window.firstResponder).kind == .webPage(editable: true))

        _ = try? await webView.evaluateJavaScript("document.getElementById('f').blur(); true")
        for _ in 0..<150 where webView.inputContext != nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(PreviewFocus(responder: window.firstResponder).kind == .webPage(editable: false))
        #expect(PreviewFocus(responder: NSTextView()).kind == .text)
        #expect(PreviewFocus(responder: window).kind == .other)
    }
}
