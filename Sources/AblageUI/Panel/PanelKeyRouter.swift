import AblageCore
import AppKit
import Carbon.HIToolbox

/// Everything a key press can do inside the panel (SPEC §5 key table).
public enum PanelCommand: Equatable, Sendable {
    case move(Int)                 // ← →
    case extend(Int)               // ⇧← ⇧→
    case selectFirst               // ⌘↑
    case selectLast                // ⌘↓
    case selectAll                 // ⌘A
    case paste(plainText: Bool)    // ↩, ⇧↩
    case copy                      // ⌘C
    case preview                   // Space
    case open                      // ⌘O
    case rename                    // ⌘R
    case edit                      // ⌘E
    case newItem                   // ⌘N
    case delete                    // ⌫
    case undo                      // ⌘Z
    case find                      // ⌘F
    case toggleSearchFocus         // Tab
    case focusResults              // ↩ in the search field
    case searchKey(SearchKey)      // ↑ ↓ ⌫ ⌥Tab in the search field (suggestions, filter browser, tokens)
    case revealInList              // ⌘G
    case newPinboard               // ⇧⌘N
    case nextList                  // ⌘→ (configurable)
    case previousList              // ⌘← (configurable)
    case togglePause               // ⌘T
    case settings                  // ⌘,
    case escape                    // Esc
    case togglePanel               // the "Ablage öffnen" shortcut while the panel is open
    case type(String)              // printable characters start a search
    case textEdit(TextEditAction)  // ⌘A/⌘C/⌘V/⌘X/⌘Z inside a text field
}

/// Standard text editing commands for text fields in the panel (the app has no visible menu bar).
public enum TextEditAction: String, Equatable, Sendable {
    case selectAll, copy, paste, cut, undo, redo

    public var selector: Selector {
        switch self {
        case .selectAll: #selector(NSText.selectAll(_:))
        case .copy: #selector(NSText.copy(_:))
        case .paste: #selector(NSText.paste(_:))
        case .cut: #selector(NSText.cut(_:))
        case .undo: Selector(("undo:"))
        case .redo: Selector(("redo:"))
        }
    }
}

/// Where keyboard focus is when a key arrives.
public enum PanelTextFocus: Equatable, Sendable {
    /// No text field: the card strip has focus.
    case none
    /// The search field.
    case search
    /// Another text field (inline rename and similar). Only Esc is taken from it.
    case other
}

public struct PanelKeyContext: Equatable, Sendable {
    public var textFocus: PanelTextFocus
    public var openPanel: KeyboardShortcut?
    public var nextList: KeyboardShortcut?
    public var previousList: KeyboardShortcut?
    /// The focused text field composes with an input method (dead key ´, pinyin): plain keys belong to it.
    public var hasMarkedText: Bool

    public init(textFocus: PanelTextFocus = .none, openPanel: KeyboardShortcut? = .openPanelDefault,
                nextList: KeyboardShortcut? = .nextListDefault, previousList: KeyboardShortcut? = .previousListDefault,
                hasMarkedText: Bool = false) {
        self.textFocus = textFocus
        self.openPanel = openPanel
        self.nextList = nextList
        self.previousList = previousList
        self.hasMarkedText = hasMarkedText
    }
}

/// Maps key presses to panel commands. Pure, so every key of the table is unit-tested.
///
/// The fixed table (⌘Z, ⌘C, ⌘F …) follows the letter printed on the key: `layoutKeyCode` is the US key code
/// of the letter the current layout types (QWERTZ: the key labelled Z sends `kVK_ANSI_Y` and becomes
/// `kVK_ANSI_Z`). The configurable shortcuts (open panel, next/previous list) stay positional, like the
/// recorder and the Carbon hot key.
public enum PanelKeyRouter {
    @MainActor
    public static func command(for event: NSEvent, context: PanelKeyContext) -> PanelCommand? {
        command(
            keyCode: event.keyCode, modifiers: event.modifierFlags, characters: event.characters, context: context,
            layoutKeyCode: KeyboardLayout.current.usKeyCode(for: event.keyCode)
        )
    }

    public static func command(
        keyCode: UInt16,
        modifiers rawModifiers: NSEvent.ModifierFlags,
        characters: String?,
        context: PanelKeyContext,
        layoutKeyCode: UInt16? = nil
    ) -> PanelCommand? {
        let modifiers = rawModifiers.intersection(KeyboardShortcut.relevantModifiers)
        let shortcut = KeyboardShortcut(keyCode: keyCode, modifiers: modifiers)
        let key = Int(layoutKeyCode ?? keyCode)
        let isArrow = [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow].contains(key)

        // While an input method composes, Esc, ↩, Tab, arrows and ⌫ edit the composition, not the panel.
        if context.hasMarkedText, context.textFocus != .none, modifiers.subtracting(.shift).isEmpty { return nil }
        if key == kVK_Escape { return .escape }
        if context.openPanel == shortcut { return .togglePanel }

        switch context.textFocus {
        case .other:
            return textEditCommand(key: key, modifiers: modifiers)
        case .search:
            return searchFieldCommand(key: key, modifiers: modifiers, shortcut: shortcut, isArrow: isArrow, context: context)
        case .none:
            break
        }

        if let next = context.nextList, next == shortcut { return .nextList }
        if let previous = context.previousList, previous == shortcut { return .previousList }

        switch (key, modifiers) {
        case (kVK_LeftArrow, []): return .move(-1)
        case (kVK_RightArrow, []): return .move(1)
        case (kVK_LeftArrow, [.shift]): return .extend(-1)
        case (kVK_RightArrow, [.shift]): return .extend(1)
        case (kVK_UpArrow, [.command]): return .selectFirst
        case (kVK_DownArrow, [.command]): return .selectLast
        case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []): return .paste(plainText: false)
        case (kVK_Return, [.shift]), (kVK_ANSI_KeypadEnter, [.shift]): return .paste(plainText: true)
        case (kVK_Space, []): return .preview
        case (kVK_Delete, []), (kVK_ForwardDelete, []), (kVK_Delete, [.command]): return .delete
        case (kVK_Tab, []): return .toggleSearchFocus
        case (kVK_ANSI_A, [.command]): return .selectAll
        case (kVK_ANSI_C, [.command]): return .copy
        case (kVK_ANSI_O, [.command]): return .open
        case (kVK_ANSI_R, [.command]): return .rename
        case (kVK_ANSI_E, [.command]): return .edit
        case (kVK_ANSI_N, [.command]): return .newItem
        case (kVK_ANSI_N, [.command, .shift]): return .newPinboard
        case (kVK_ANSI_Z, [.command]): return .undo
        case (kVK_ANSI_F, [.command]): return .find
        case (kVK_ANSI_G, [.command]): return .revealInList
        case (kVK_ANSI_T, [.command]): return .togglePause
        case (kVK_ANSI_Comma, [.command]): return .settings
        default: break
        }

        if !modifiers.contains(.command), !modifiers.contains(.control), let text = printable(characters) {
            return .type(text)
        }
        return nil
    }

    private static func searchFieldCommand(
        key: Int, modifiers: NSEvent.ModifierFlags, shortcut: KeyboardShortcut, isArrow: Bool, context: PanelKeyContext
    ) -> PanelCommand? {
        // Configurable list shortcuts work in the field unless they are arrow keys (caret movement).
        if !isArrow {
            if let next = context.nextList, next == shortcut { return .nextList }
            if let previous = context.previousList, previous == shortcut { return .previousList }
        }
        switch (key, modifiers) {
        case (kVK_Tab, []): return .toggleSearchFocus
        case (kVK_Tab, [.option]), (kVK_Tab, [.shift]): return .searchKey(.backTab)
        case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []): return .focusResults
        case (kVK_DownArrow, []): return .searchKey(.down)
        case (kVK_UpArrow, []): return .searchKey(.up)
        case (kVK_Delete, []): return .searchKey(.deleteBackward)
        case (kVK_ANSI_F, [.command]): return .find
        case (kVK_ANSI_G, [.command]): return .revealInList
        // Item commands without a meaning in a text field act on the selected result, so ⌘R right after
        // typing a search renames instead of doing nothing.
        case (kVK_ANSI_O, [.command]): return .open
        case (kVK_ANSI_R, [.command]): return .rename
        case (kVK_ANSI_E, [.command]): return .edit
        case (kVK_ANSI_N, [.command]): return .newItem
        case (kVK_ANSI_N, [.command, .shift]): return .newPinboard
        case (kVK_ANSI_T, [.command]): return .togglePause
        case (kVK_ANSI_Comma, [.command]): return .settings
        default: return textEditCommand(key: key, modifiers: modifiers)
        }
    }

    /// ⌘A/⌘C/⌘V/⌘X/⌘Z/⇧⌘Z for text fields: the panel does not activate the app, so the main menu
    /// cannot be relied on for these key equivalents.
    private static func textEditCommand(key: Int, modifiers: NSEvent.ModifierFlags) -> PanelCommand? {
        switch (key, modifiers) {
        case (kVK_ANSI_A, [.command]): .textEdit(.selectAll)
        case (kVK_ANSI_C, [.command]): .textEdit(.copy)
        case (kVK_ANSI_V, [.command]): .textEdit(.paste)
        case (kVK_ANSI_X, [.command]): .textEdit(.cut)
        case (kVK_ANSI_Z, [.command]): .textEdit(.undo)
        case (kVK_ANSI_Z, [.command, .shift]): .textEdit(.redo)
        default: nil
        }
    }

    /// Whether holding the key down may repeat the command. Moving, typing and undo repeat like in text fields;
    /// everything else acts once per press, so a held ⌫ does not delete one item after the other and a held
    /// Space does not open and close the preview.
    public static func acceptsRepeat(_ command: PanelCommand) -> Bool {
        switch command {
        case .move, .extend, .type, .searchKey, .textEdit, .undo, .nextList, .previousList: true
        default: false
        }
    }

    /// The typed text if it is printable (no control characters, no function-key private-use characters).
    static func printable(_ characters: String?) -> String? {
        guard let characters, !characters.isEmpty else { return nil }
        for scalar in characters.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) { return nil }
            if (0xF700...0xF8FF).contains(scalar.value) { return nil }
        }
        return characters
    }
}
