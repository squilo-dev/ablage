import AppKit
import Carbon.HIToolbox
import Testing
@testable import AblageCore
@testable import AblageUI

/// Keyboard focus, key repeat and input method composition in the panel. The panel window is created but never
/// shown or made key; first responder changes work on a window that is not on screen.
@Suite("Fokus und Fenster")
@MainActor
struct FocusTests {
    /// Panel over five items (display order e, d, c, b, a) with its window controller; the strip has focus.
    private func makePanel() throws -> (PanelWindowController, [ItemID], TempDir) {
        let (context, dir) = try makeContext()
        let inserted = try insertTexts(["a", "b", "c", "d", "e"], into: context.store)
        let model = PanelModel(context: context)
        let controller = PanelWindowController(model: model)
        model.prepareForShow(list: .history)
        return (controller, Array(inserted.reversed()), dir)
    }

    /// Lets SwiftUI apply focus and layout changes.
    private func spin(_ seconds: Double = 0.25) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    /// Lays the panel out off screen (never ordered in) with the strip as first responder.
    private func layOut(_ controller: PanelWindowController) {
        controller.panel.setFrame(NSRect(x: -6000, y: -6000, width: 1400, height: 300), display: false)
        controller.panel.contentView?.layoutSubtreeIfNeeded()
        controller.model.focusStrip()
        spin()
    }

    private func keyEvent(_ keyCode: Int, characters: String, repeat isRepeat: Bool = false) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: isRepeat,
            keyCode: UInt16(keyCode)
        ))
    }

    // MARK: Key repeat

    @Test func heldDeleteKeyDeletesOnce() throws {
        let (controller, ids, dir) = try makePanel()
        let model = controller.model
        #expect(controller.handleKey(try keyEvent(kVK_Delete, characters: "\u{7F}")))
        #expect(model.ids.count == 4)
        for _ in 0..<10 {
            // Repeats are taken (no beep, nothing reaches the field) but do not delete.
            #expect(controller.handleKey(try keyEvent(kVK_Delete, characters: "\u{7F}", repeat: true)))
        }
        #expect(model.ids.count == 4)
        #expect(!model.ids.contains(ids[0]))
        _ = dir
    }

    @Test func heldSpaceDoesNotToggleThePreview() throws {
        let (controller, _, dir) = try makePanel()
        let model = controller.model
        #expect(controller.handleKey(try keyEvent(kVK_Space, characters: " ")))
        #expect(model.preview.isVisible)
        for _ in 0..<5 { _ = controller.handleKey(try keyEvent(kVK_Space, characters: " ", repeat: true)) }
        #expect(model.preview.isVisible)
        _ = dir
    }

    @Test func heldArrowKeysStillMove() throws {
        let (controller, ids, dir) = try makePanel()
        let model = controller.model
        #expect(controller.handleKey(try keyEvent(kVK_RightArrow, characters: "\u{F703}")))
        #expect(controller.handleKey(try keyEvent(kVK_RightArrow, characters: "\u{F703}", repeat: true)))
        #expect(controller.handleKey(try keyEvent(kVK_RightArrow, characters: "\u{F703}", repeat: true)))
        #expect(model.selection == [ids[3]])
        _ = dir
    }

    // MARK: Prompts take the keyboard

    @Test func promptTakesKeysFromTheSearchField() throws {
        let (controller, ids, dir) = try makePanel()
        let model = controller.model
        layOut(controller)
        model.search.beginTyping("a")
        spin()
        #expect(controller.textFocus() == .search)
        model.context.preferences.pasteMode = .activeApp
        model.paste([ids[0]], plainText: false)
        spin()
        #expect(model.prompt != nil)
        #expect(controller.textFocus() == .none)
        // Letters do not change the search behind the question, ↩ answers it.
        #expect(controller.handleKey(try keyEvent(kVK_ANSI_H, characters: "h")))
        #expect(model.search.text == "a")
        #expect(controller.handleKey(try keyEvent(kVK_Return, characters: "\r")))
        #expect(model.prompt == nil)
        _ = dir
    }

    // MARK: Input method composition

    @Test func composingKeysBelongToTheField() {
        func command(_ key: Int, _ modifiers: NSEvent.ModifierFlags = [], focus: PanelTextFocus,
                     marked: Bool) -> PanelCommand? {
            PanelKeyRouter.command(keyCode: UInt16(key), modifiers: modifiers, characters: nil,
                                   context: PanelKeyContext(textFocus: focus, hasMarkedText: marked))
        }
        for focus in [PanelTextFocus.search, .other] {
            #expect(command(kVK_Escape, focus: focus, marked: true) == nil)
            #expect(command(kVK_Return, focus: focus, marked: true) == nil)
            #expect(command(kVK_Tab, focus: focus, marked: true) == nil)
            #expect(command(kVK_DownArrow, focus: focus, marked: true) == nil)
            #expect(command(kVK_Delete, focus: focus, marked: true) == nil)
            #expect(command(kVK_Escape, focus: focus, marked: false) == .escape)
            // Shortcuts with ⌘ still work.
            #expect(command(kVK_ANSI_V, [.command, .shift], focus: focus, marked: true) == .togglePanel)
        }
        #expect(command(kVK_Return, focus: .search, marked: false) == .focusResults)
    }

    @Test func escapeDuringCompositionKeepsTheSearch() throws {
        let (controller, _, dir) = try makePanel()
        let model = controller.model
        layOut(controller)
        model.search.beginTyping("a")
        spin()
        let editor = try #require(controller.panel.firstResponder as? NSTextView)
        // German dead key ´: marked text until the next letter.
        editor.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.hasMarkedText())
        #expect(!controller.handleKey(try keyEvent(kVK_Escape, characters: "\u{1B}")))
        #expect(model.search.isActive)
        editor.unmarkText()
        #expect(controller.handleKey(try keyEvent(kVK_Escape, characters: "\u{1B}")))
        #expect(!model.search.isActive)
        _ = dir
    }

    // MARK: Fields take the keyboard when they appear

    /// The field editor of the `FocusedTextField` that has the keyboard, if any.
    private func focusedFieldEditor(_ controller: PanelWindowController) -> NSTextView? {
        guard let editor = controller.panel.firstResponder as? NSTextView,
              (editor.delegate as? NSObject) is FocusingTextFieldView else { return nil }
        return editor
    }

    private func focusingFields(in view: NSView) -> [FocusingTextFieldView] {
        (view as? FocusingTextFieldView).map { [$0] } ?? view.subviews.flatMap(focusingFields(in:))
    }

    private func type(_ text: String, into editor: NSTextView) {
        editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    @Test func newPinboardSheetTakesTheKeyboard() throws {
        let (controller, _, dir) = try makePanel()
        let model = controller.model
        layOut(controller)
        model.perform(.newPinboard)
        spin()
        let editor = try #require(focusedFieldEditor(controller))
        #expect(focusingFields(in: try #require(controller.panel.contentView)).count == 1)
        #expect(controller.textFocus() == .other)
        // Letters are left to the field, not turned into a search.
        #expect(!controller.handleKey(try keyEvent(kVK_ANSI_A, characters: "A")))
        type("Arbeit", into: editor)
        #expect(model.pinboards.draft?.name == "Arbeit")
        #expect(!model.search.isActive)
        editor.insertNewline(nil)
        #expect(model.pinboards.draft == nil)
        #expect(model.context.store.pinboards.map(\.name) == ["Arbeit"])
        _ = dir
    }

    @Test func editPinboardSheetTakesTheKeyboard() throws {
        let (controller, _, dir) = try makePanel()
        let model = controller.model
        let board = try model.context.store.createPinboard(name: "Uni", color: .green)
        layOut(controller)
        model.pinboards.beginEdit(board.id)
        spin()
        let editor = try #require(focusedFieldEditor(controller))
        #expect(editor.string == "Uni")
        editor.selectAll(nil)
        type("Studium", into: editor)
        editor.insertNewline(nil)
        #expect(model.context.store.pinboard(board.id)?.name == "Studium")
        _ = dir
    }

    @Test func renameFieldTakesTheKeyboard() throws {
        let (controller, ids, dir) = try makePanel()
        let model = controller.model
        layOut(controller)
        #expect(model.perform(.rename))
        spin()
        let editor = try #require(focusedFieldEditor(controller))
        #expect(controller.textFocus() == .other)
        #expect(!controller.handleKey(try keyEvent(kVK_ANSI_Z, characters: "Z")))
        type("Zebra Titel", into: editor)
        #expect(model.edit.renameText == "Zebra Titel")
        editor.insertNewline(nil)
        #expect(model.edit.renamingItemID == nil)
        #expect(model.context.store.item(ids[0])?.title == "Zebra Titel")
        #expect(!model.search.isActive)
        _ = dir
    }

    @Test func escapeCancelsTheRename() throws {
        let (controller, ids, dir) = try makePanel()
        let model = controller.model
        layOut(controller)
        model.perform(.rename)
        spin()
        type("Weg", into: try #require(focusedFieldEditor(controller)))
        #expect(controller.handleKey(try keyEvent(kVK_Escape, characters: "\u{1B}")))
        spin()
        #expect(model.edit.renamingItemID == nil)
        #expect(model.context.store.item(ids[0])?.title == nil)
        _ = dir
    }

    @Test func typingOutsideTheRenameFieldEndsTheRename() throws {
        // No window: the rename field never gets the keyboard, so letters reach the strip as `.type`.
        let (context, dir) = try makeContext()
        _ = try insertTexts(["a", "b"], into: context.store)
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        #expect(model.perform(.rename))
        #expect(model.edit.renamingItemID != nil)
        model.perform(.type("n"))
        // No rename stays open out of sight; Esc now closes the search.
        #expect(model.edit.renamingItemID == nil)
        #expect(model.search.isActive)
        model.perform(.escape)
        #expect(!model.search.isActive)
        _ = dir
    }

    // MARK: Closing the panel keeps a rename

    @Test func hidingThePanelSavesTheCardRename() throws {
        let (controller, ids, dir) = try makePanel()
        let model = controller.model
        layOut(controller)
        model.perform(.rename)
        spin()
        type("Neuer Titel", into: try #require(focusedFieldEditor(controller)))
        model.didHide()
        spin()
        #expect(model.edit.renamingItemID == nil)
        #expect(model.context.store.item(ids[0])?.title == "Neuer Titel")
        _ = dir
    }

    @Test func hidingThePanelSavesTheTabRename() throws {
        let (context, dir) = try makeContext()
        let model = PanelModel(context: context)
        let board = try context.store.createPinboard(name: "Arbeit", color: .blue)
        model.prepareForShow(list: .history)
        model.pinboards.beginRename(board.id)
        #expect(model.pinboards.renameText == "Arbeit")
        model.pinboards.renameText = "Projekte"
        model.didHide()
        #expect(model.pinboards.renamingID == nil)
        #expect(context.store.pinboard(board.id)?.name == "Projekte")
        // A blank name keeps the old one.
        model.prepareForShow(list: .history)
        model.pinboards.beginRename(board.id)
        model.pinboards.renameText = "  "
        model.didHide()
        #expect(context.store.pinboard(board.id)?.name == "Projekte")
        _ = dir
    }

    // MARK: Screen sharing

    /// The windows are created but never shown; only their `sharingType` is checked.
    @Test func screenSharingSettingReachesOpenWindows() async throws {
        let (context, dir) = try makeContext()
        context.preferences.showDuringScreenSharing = false
        let app = AblageApp(context: context)
        let edit = app.panelModel.edit
        let editor = EditorWindowController(session: edit.makeNewTextSession(in: .history))
        edit.window = editor
        let preview = PreviewWindowController(controller: app.panelModel.preview)
        app.panelModel.preview.window = preview
        app.observePreferences()
        #expect(editor.window.sharingType == .none)
        #expect(preview.window.sharingType == .none)

        context.preferences.showDuringScreenSharing = true
        try await Task.sleep(for: .milliseconds(50))
        #expect(app.panelWindow.panel.sharingType == .readOnly)
        #expect(editor.window.sharingType == .readOnly)
        #expect(preview.window.sharingType == .readOnly)

        context.preferences.showDuringScreenSharing = false
        try await Task.sleep(for: .milliseconds(50))
        #expect(app.panelWindow.panel.sharingType == .none)
        #expect(editor.window.sharingType == .none)
        #expect(preview.window.sharingType == .none)
        edit.window = nil
        _ = dir
    }

    // MARK: Einstellungen and Über Ablage give the keyboard back

    @Test func closingTheLastWindowReturnsToThePreviousApp() {
        let other = NSRunningApplication.current
        // Ablage active, nothing else open: back to the app that was active before.
        #expect(ActivationReturn.decide(isActive: true, titledWindowOpen: false, previous: other,
                                        windowsVisible: false) == .activate(other))
        // Also while an editor or the panel is still on screen (they work without activating Ablage).
        #expect(ActivationReturn.decide(isActive: true, titledWindowOpen: false, previous: other,
                                        windowsVisible: true) == .activate(other))
        // The user already went to another app, or the other window (Einstellungen / Über Ablage) is still open.
        #expect(ActivationReturn.decide(isActive: false, titledWindowOpen: false, previous: other,
                                        windowsVisible: false) == .stay)
        #expect(ActivationReturn.decide(isActive: true, titledWindowOpen: true, previous: other,
                                        windowsVisible: false) == .stay)
        // No app to return to: hide, unless that would take an editor or the panel away.
        #expect(ActivationReturn.decide(isActive: true, titledWindowOpen: false, previous: nil,
                                        windowsVisible: false) == .hide)
        #expect(ActivationReturn.decide(isActive: true, titledWindowOpen: false, previous: nil,
                                        windowsVisible: true) == .stay)
    }

    @Test func previousAppIsNeverAblageItself() {
        let tracker = ActivationReturn()
        let before = tracker.previousApp
        tracker.remember(.current)
        #expect(tracker.previousApp == before)
        #expect(tracker.previousApp?.processIdentifier != ProcessInfo.processInfo.processIdentifier)
    }

    @Test func settingsAndAboutWindowsReportClosing() throws {
        let (context, dir) = try makeContext()
        let settings = SettingsWindowController(context: context, hotKeys: nil)
        #expect(settings.makeWindow().delegate === settings)
        #expect(settings.makeAboutWindow().delegate === settings)
        #expect(!settings.hasOpenWindow)
        _ = dir
    }

    // MARK: Quitting with unsaved edits

    /// A panel with an open "Neuer Texteintrag" editor holding `text` (snapshot mode: no window).
    private func panelWithNewText(_ text: String) throws -> (PanelModel, EditorSession, TempDir) {
        let (context, dir) = try makeContext()
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        model.perform(.newItem)
        let session = try #require(model.edit.session)
        guard case .text(let document) = session.content else { throw TestFailure.noText }
        document.setContent(NSAttributedString(string: text))
        return (model, session, dir)
    }

    private enum TestFailure: Error { case noText }

    @Test func quittingAsksAboutUnsavedEdits() throws {
        let (model, session, dir) = try panelWithNewText("Absatz für später")
        var replies: [Bool] = []
        #expect(model.edit.terminationReply { replies.append($0) } == .terminateLater)
        #expect(session.isConfirmingClose)
        #expect(replies.isEmpty)
        // "Abbrechen": Ablage keeps running, the text stays.
        session.resolveClose(.cancel)
        #expect(replies == [false])
        #expect(model.edit.session === session)
        // "Verwerfen": Ablage may quit.
        #expect(model.edit.terminationReply { replies.append($0) } == .terminateLater)
        session.resolveClose(.discard)
        #expect(replies == [false, true])
        #expect(model.edit.session == nil)
        #expect(model.context.store.count(in: .history) == 0)
        // Nothing open: quit at once.
        #expect(model.edit.terminationReply { replies.append($0) } == .terminateNow)
        #expect(replies == [false, true])
        _ = dir
    }

    @Test func quittingCanSaveFirst() async throws {
        let (model, session, dir) = try panelWithNewText("Absatz für später")
        var replies: [Bool] = []
        #expect(model.edit.terminationReply { replies.append($0) } == .terminateLater)
        session.resolveClose(.save)
        let deadline = Date().addingTimeInterval(10 * Double(TestTiming.factor))
        while replies.isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(replies == [true])
        #expect(model.context.store.count(in: .history) == 1)
        _ = dir
    }

    @Test func blankNewTextQuitsWithoutAsking() throws {
        let (model, _, dir) = try panelWithNewText("   ")
        #expect(model.edit.terminationReply { _ in } == .terminateNow)
        _ = dir
    }
}
