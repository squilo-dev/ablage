import AppKit
import Carbon.HIToolbox
import Testing
@testable import AblageCore
@testable import AblageUI

@Suite("PanelKeyRouter")
struct KeyRouterTests {
    private func command(_ key: Int, _ modifiers: NSEvent.ModifierFlags = [], chars: String? = nil,
                         focus: PanelTextFocus = .none) -> PanelCommand? {
        PanelKeyRouter.command(keyCode: UInt16(key), modifiers: modifiers, characters: chars,
                               context: PanelKeyContext(textFocus: focus))
    }

    @Test func cardStripTable() {
        #expect(command(kVK_LeftArrow) == .move(-1))
        #expect(command(kVK_RightArrow) == .move(1))
        #expect(command(kVK_LeftArrow, .shift) == .extend(-1))
        #expect(command(kVK_RightArrow, .shift) == .extend(1))
        #expect(command(kVK_UpArrow, .command) == .selectFirst)
        #expect(command(kVK_DownArrow, .command) == .selectLast)
        #expect(command(kVK_ANSI_A, .command) == .selectAll)
        #expect(command(kVK_Return) == .paste(plainText: false))
        #expect(command(kVK_ANSI_KeypadEnter) == .paste(plainText: false))
        #expect(command(kVK_Return, .shift) == .paste(plainText: true))
        #expect(command(kVK_ANSI_C, .command) == .copy)
        #expect(command(kVK_Space, chars: " ") == .preview)
        #expect(command(kVK_ANSI_O, .command) == .open)
        #expect(command(kVK_ANSI_R, .command) == .rename)
        #expect(command(kVK_ANSI_E, .command) == .edit)
        #expect(command(kVK_ANSI_N, .command) == .newItem)
        #expect(command(kVK_ANSI_N, [.command, .shift]) == .newPinboard)
        #expect(command(kVK_Delete) == .delete)
        #expect(command(kVK_ForwardDelete) == .delete)
        #expect(command(kVK_Delete, .command) == .delete)
        #expect(command(kVK_ANSI_Z, .command) == .undo)
        #expect(command(kVK_ANSI_F, .command) == .find)
        #expect(command(kVK_Tab) == .toggleSearchFocus)
        #expect(command(kVK_ANSI_G, .command) == .revealInList)
        #expect(command(kVK_ANSI_T, .command) == .togglePause)
        #expect(command(kVK_ANSI_Comma, .command) == .settings)
        #expect(command(kVK_RightArrow, .command) == .nextList)
        #expect(command(kVK_LeftArrow, .command) == .previousList)
        #expect(command(kVK_Escape) == .escape)
        #expect(command(kVK_ANSI_V, [.command, .shift]) == .togglePanel)
    }

    @Test func typingStartsSearch() {
        #expect(command(kVK_ANSI_H, chars: "h") == .type("h"))
        #expect(command(kVK_ANSI_H, .shift, chars: "H") == .type("H"))
        #expect(command(kVK_ANSI_U, .option, chars: "ü") == .type("ü"))
        // ⌘-combinations outside the table and function keys do nothing.
        #expect(command(kVK_ANSI_K, .command, chars: "k") == nil)
        #expect(command(kVK_ANSI_K, .control, chars: "\u{0B}") == nil)
        #expect(command(kVK_F5, chars: "\u{F708}") == nil)
    }

    @Test func irrelevantModifierFlagsAreIgnored() {
        #expect(command(kVK_LeftArrow, [.numericPad, .function]) == .move(-1))
        #expect(command(kVK_ANSI_C, [.command, .capsLock]) == .copy)
    }

    @Test func searchFieldKeepsTextEditing() {
        #expect(command(kVK_LeftArrow, focus: .search) == nil)
        #expect(command(kVK_LeftArrow, .command, focus: .search) == nil)
        #expect(command(kVK_ANSI_H, chars: "h", focus: .search) == nil)
        #expect(command(kVK_Space, chars: " ", focus: .search) == nil)
        #expect(command(kVK_Delete, focus: .search) == .searchKey(.deleteBackward))
        #expect(command(kVK_ForwardDelete, focus: .search) == nil)
        #expect(command(kVK_Return, focus: .search) == .focusResults)
        #expect(command(kVK_DownArrow, focus: .search) == .searchKey(.down))
        #expect(command(kVK_UpArrow, focus: .search) == .searchKey(.up))
        #expect(command(kVK_Tab, focus: .search) == .toggleSearchFocus)
        #expect(command(kVK_Tab, .option, chars: "\t", focus: .search) == .searchKey(.backTab))
        #expect(command(kVK_Tab, .shift, chars: "\u{19}", focus: .search) == .searchKey(.backTab))
        #expect(command(kVK_Escape, focus: .search) == .escape)
        #expect(command(kVK_ANSI_F, .command, focus: .search) == .find)
        #expect(command(kVK_ANSI_T, .command, focus: .search) == .togglePause)
        #expect(command(kVK_ANSI_R, .command, focus: .search) == .rename)
        #expect(command(kVK_ANSI_E, .command, focus: .search) == .edit)
        #expect(command(kVK_ANSI_O, .command, focus: .search) == .open)
        #expect(command(kVK_ANSI_N, .command, focus: .search) == .newItem)
        // Inline rename and other fields keep their keys.
        #expect(command(kVK_ANSI_R, .command, focus: .other) == nil)
        #expect(command(kVK_ANSI_A, .command, focus: .search) == .textEdit(.selectAll))
        #expect(command(kVK_ANSI_C, .command, focus: .search) == .textEdit(.copy))
        #expect(command(kVK_ANSI_V, .command, focus: .search) == .textEdit(.paste))
        #expect(command(kVK_ANSI_X, .command, focus: .search) == .textEdit(.cut))
        #expect(command(kVK_ANSI_Z, .command, focus: .search) == .textEdit(.undo))
        #expect(command(kVK_ANSI_Z, [.command, .shift], focus: .search) == .textEdit(.redo))
        #expect(command(kVK_ANSI_V, [.command, .shift], focus: .search) == .togglePanel)
    }

    @Test func otherTextFieldsOnlyGiveUpEscapeAndEditing() {
        #expect(command(kVK_Escape, focus: .other) == .escape)
        #expect(command(kVK_Return, focus: .other) == nil)
        #expect(command(kVK_LeftArrow, focus: .other) == nil)
        #expect(command(kVK_ANSI_H, chars: "h", focus: .other) == nil)
        #expect(command(kVK_ANSI_A, .command, focus: .other) == .textEdit(.selectAll))
        #expect(command(kVK_ANSI_V, .command, focus: .other) == .textEdit(.paste))
    }

    @Test func customListShortcuts() {
        let custom = PanelKeyContext(
            nextList: KeyboardShortcut(keyCode: UInt16(kVK_ANSI_L), modifiers: [.option, .command]),
            previousList: KeyboardShortcut(keyCode: UInt16(kVK_ANSI_K), modifiers: [.option, .command])
        )
        func cmd(_ key: Int, _ modifiers: NSEvent.ModifierFlags, _ context: PanelKeyContext) -> PanelCommand? {
            PanelKeyRouter.command(keyCode: UInt16(key), modifiers: modifiers, characters: nil, context: context)
        }
        #expect(cmd(kVK_ANSI_L, [.option, .command], custom) == .nextList)
        #expect(cmd(kVK_ANSI_K, [.option, .command], custom) == .previousList)
        #expect(cmd(kVK_RightArrow, .command, custom) == nil)
        var inSearch = custom
        inSearch.textFocus = .search
        #expect(cmd(kVK_ANSI_L, [.option, .command], inSearch) == .nextList)
        var noOpen = PanelKeyContext(openPanel: nil)
        noOpen.textFocus = .none
        #expect(cmd(kVK_ANSI_V, [.command, .shift], noOpen) == nil)
    }

    /// QWERTZ: the key labelled "Z" sends `kVK_ANSI_Y`. Fixed panel keys follow the printed letter, the
    /// configurable list shortcuts stay positional (like the recorder and the Carbon hot key).
    @MainActor @Test func fixedKeysFollowTheLayout() {
        let german = KeyboardLayout(character: { code in
            switch Int(code) {
            case kVK_ANSI_Y: "z"
            case kVK_ANSI_Z: "y"
            default: KeyboardLayout.ansi.character(code)
            }
        })
        func cmd(_ key: Int, _ modifiers: NSEvent.ModifierFlags, _ context: PanelKeyContext) -> PanelCommand? {
            PanelKeyRouter.command(keyCode: UInt16(key), modifiers: modifiers, characters: nil, context: context,
                                   layoutKeyCode: german.usKeyCode(for: UInt16(key)))
        }
        #expect(cmd(kVK_ANSI_Y, .command, PanelKeyContext()) == .undo)
        #expect(cmd(kVK_ANSI_Z, .command, PanelKeyContext()) == nil)
        #expect(cmd(kVK_ANSI_Y, .command, PanelKeyContext(textFocus: .search)) == .textEdit(.undo))
        #expect(cmd(kVK_ANSI_Y, [.command, .shift], PanelKeyContext(textFocus: .other)) == .textEdit(.redo))
        #expect(cmd(kVK_ANSI_C, .command, PanelKeyContext()) == .copy)
        let positional = PanelKeyContext(
            nextList: KeyboardShortcut(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.option, .command]),
            previousList: nil
        )
        #expect(cmd(kVK_ANSI_Z, [.option, .command], positional) == .nextList)
        #expect(ShortcutValidator.panelCommandName(
            for: KeyboardShortcut(keyCode: UInt16(kVK_ANSI_Y), modifiers: .command), layout: german) == "Widerrufen")
        #expect(ShortcutValidator.panelCommandName(
            for: KeyboardShortcut(keyCode: UInt16(kVK_ANSI_Z), modifiers: .command), layout: german) == nil)
    }
}
