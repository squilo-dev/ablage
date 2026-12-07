import AppKit
import Carbon.HIToolbox

/// A global or panel shortcut stored as virtual key code + modifier flags.
public struct KeyboardShortcut: Hashable, Sendable, Codable {
    /// Virtual key code (`kVK_*`).
    public var keyCode: UInt16
    /// Raw value of `NSEvent.ModifierFlags`, reduced to ⌃⌥⇧⌘.
    public var modifiers: UInt

    public init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.relevantModifiers).rawValue
    }

    public static let relevantModifiers: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    public var modifierFlags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    /// Modifiers for Carbon `RegisterEventHotKey`.
    public var carbonModifiers: UInt32 {
        var result: UInt32 = 0
        let flags = modifierFlags
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        return result
    }

    /// Display string such as "⇧⌘V" (modifier order ⌃⌥⇧⌘ as in macOS menus).
    public var displayString: String {
        var result = ""
        let flags = modifierFlags
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option) { result += "⌥" }
        if flags.contains(.shift) { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }
        return result + Self.keyName(for: keyCode)
    }

    /// True for `event` when key code and relevant modifiers match.
    public func matches(_ event: NSEvent) -> Bool {
        event.keyCode == keyCode && event.modifierFlags.intersection(Self.relevantModifiers) == modifierFlags
    }

    // MARK: Defaults (SPEC §8)

    /// ⇧⌘V – open the panel.
    public static let openPanelDefault = KeyboardShortcut(keyCode: UInt16(kVK_ANSI_V), modifiers: [.shift, .command])
    /// ⌘→ – next list.
    public static let nextListDefault = KeyboardShortcut(keyCode: UInt16(kVK_RightArrow), modifiers: [.command])
    /// ⌘← – previous list.
    public static let previousListDefault = KeyboardShortcut(keyCode: UInt16(kVK_LeftArrow), modifiers: [.command])

    // MARK: Key names

    static func keyName(for keyCode: UInt16) -> String {
        if let name = specialKeys[Int(keyCode)] { return name }
        if let name = ansiKeys[Int(keyCode)] { return name }
        return "Taste \(keyCode)"
    }

    /// Function keys F1–F20 in order (their key codes are not contiguous).
    public static let functionKeyCodes: [Int] = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    private static let specialKeys: [Int: String] = {
        var names: [Int: String] = [
            kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Leertaste", kVK_Delete: "⌫", kVK_Escape: "⎋",
            kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_DownArrow: "↓", kVK_UpArrow: "↑",
            kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_ANSI_KeypadEnter: "⌤",
            kVK_ANSI_KeypadClear: "⌧", kVK_Help: "Hilfe",
        ]
        for (index, code) in functionKeyCodes.enumerated() { names[code] = "F\(index + 1)" }
        return names
    }()

    private static let ansiKeys: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E", kVK_ANSI_F: "F",
        kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R",
        kVK_ANSI_S: "S", kVK_ANSI_T: "T", kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
        kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".",
        kVK_ANSI_Slash: "/", kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`",
    ]
}
