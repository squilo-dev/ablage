import AblageCore
import AppKit
import Carbon.HIToolbox

/// Key names for the current keyboard layout. `KeyboardShortcut` stores positional key codes (`kVK_ANSI_*`),
/// so on a German layout the key labelled "Z" has the code of the US "Y". The recorder shows what is printed
/// on the key and compares menu key equivalents (characters) through this table.
@MainActor
struct KeyboardLayout {
    /// Character typed by `keyCode` without modifiers ("z", "ß", "ö"). Nil for keys without a character.
    var character: (UInt16) -> String?

    /// The layout macOS currently uses (ASCII-capable, so a Cyrillic input source still maps to letters).
    static let current = KeyboardLayout(character: { systemCharacter(for: $0) })

    /// US positions, for tests.
    static let ansi = KeyboardLayout(character: { keyCode in
        let name = KeyboardShortcut(keyCode: keyCode, modifiers: []).displayString
        return name.count == 1 ? name.lowercased() : nil
    })

    /// Display string with the key as printed on the current layout: "⇧⌘V", "⌥⌘Z", "⌘←".
    func displayString(for shortcut: KeyboardShortcut) -> String {
        let generic = shortcut.displayString
        let flags = shortcut.modifierFlags
        var prefix = ""
        if flags.contains(.control) { prefix += "⌃" }
        if flags.contains(.option) { prefix += "⌥" }
        if flags.contains(.shift) { prefix += "⇧" }
        if flags.contains(.command) { prefix += "⌘" }
        guard !Self.namedKeys.contains(Int(shortcut.keyCode)),
              let character = character(shortcut.keyCode), !character.isEmpty else { return generic }
        // "ß".uppercased() is "SS": keep characters whose capital form is longer.
        let upper = character.uppercased()
        return prefix + (upper.count == character.count ? upper : character)
    }

    /// Key code that types `character` (lowercased) without modifiers, for menu key equivalents.
    func keyCode(for character: String) -> UInt16? {
        if let special = Self.specialKeyEquivalents[character] { return special }
        let wanted = character.lowercased()
        for code in UInt16(0)..<128 where !Self.namedKeys.contains(Int(code)) {
            if self.character(code) == wanted { return code }
        }
        return nil
    }

    /// The US key code of the letter `keyCode` types on this layout: on QWERTZ the key at the US "Y" position
    /// types "z" and becomes `kVK_ANSI_Z`. Keys without a letter on a US key keep their code. Used by the panel
    /// and editor key routers, so ⌘Z, ⌘C … follow the printed letter.
    func usKeyCode(for keyCode: UInt16) -> UInt16 {
        guard !Self.namedKeys.contains(Int(keyCode)), let typed = character(keyCode),
              let usCode = Self.ansi.keyCode(for: typed) else { return keyCode }
        return usCode
    }

    /// Keys with a fixed symbol or name (arrows, return, F-keys …): shown with the Core names.
    static let namedKeys: Set<Int> = functionKeys.union([
        kVK_Return, kVK_Tab, kVK_Space, kVK_Delete, kVK_Escape, kVK_ForwardDelete, kVK_LeftArrow, kVK_RightArrow,
        kVK_DownArrow, kVK_UpArrow, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_ANSI_KeypadEnter,
        kVK_ANSI_KeypadClear, kVK_Help,
    ])

    /// F-keys (F1–F20) may be used without modifiers.
    static let functionKeys = Set(KeyboardShortcut.functionKeyCodes)

    /// Menu key equivalent of F1–F20 (`NSF1FunctionKey` …), nil for other keys.
    static func functionKeyEquivalent(for keyCode: UInt16) -> String? {
        guard let index = KeyboardShortcut.functionKeyCodes.firstIndex(of: Int(keyCode)) else { return nil }
        return String(UnicodeScalar(UInt16(NSF1FunctionKey + index))!)
    }

    /// Menu key equivalents for keys without a printable character.
    private static let specialKeyEquivalents: [String: UInt16] = {
        func key(_ value: Int) -> String { String(UnicodeScalar(UInt16(value))!) }
        var keys: [String: UInt16] = [
            key(NSLeftArrowFunctionKey): UInt16(kVK_LeftArrow), key(NSRightArrowFunctionKey): UInt16(kVK_RightArrow),
            key(NSUpArrowFunctionKey): UInt16(kVK_UpArrow), key(NSDownArrowFunctionKey): UInt16(kVK_DownArrow),
            "\r": UInt16(kVK_Return), "\t": UInt16(kVK_Tab), " ": UInt16(kVK_Space),
            "\u{8}": UInt16(kVK_Delete), "\u{7F}": UInt16(kVK_Delete), "\u{1B}": UInt16(kVK_Escape),
        ]
        for code in KeyboardShortcut.functionKeyCodes {
            if let equivalent = functionKeyEquivalent(for: UInt16(code)) { keys[equivalent] = UInt16(code) }
        }
        return keys
    }()

    private static func systemCharacter(for keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String? in
            guard let base = raw.baseAddress else { return nil }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            var deadKeyState: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                layout, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeyState, characters.count, &length, &characters
            )
            guard status == noErr, length > 0 else { return nil }
            let string = String(utf16CodeUnits: characters, count: length)
            guard let scalar = string.unicodeScalars.first, !CharacterSet.controlCharacters.contains(scalar) else {
                return nil
            }
            return string.lowercased()
        }
    }
}

/// Key combinations macOS uses itself.
@MainActor
enum SystemShortcuts {
    /// Enabled system-wide shortcuts from System Settings > Tastatur > Tastaturkurzbefehle
    /// (Mission Control, Bildschirmfoto, Spotlight …) via `CopySymbolicHotKeys`.
    static func symbolicHotKeys() -> Set<KeyboardShortcut> {
        var unmanaged: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&unmanaged) == noErr,
              let entries = unmanaged?.takeRetainedValue() as? [[String: Any]] else { return [] }
        var result = Set<KeyboardShortcut>()
        for entry in entries {
            guard (entry["kHISymbolicHotKeyEnabled"] as? Bool) == true,
                  let code = (entry["kHISymbolicHotKeyCode"] as? NSNumber)?.intValue, code >= 0, code < 0xFFFF,
                  let carbon = (entry["kHISymbolicHotKeyModifiers"] as? NSNumber)?.intValue else { continue }
            result.insert(KeyboardShortcut(keyCode: UInt16(code), modifiers: modifierFlags(carbon: carbon)))
        }
        return result
    }

    static func modifierFlags(carbon: Int) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if carbon & cmdKey != 0 { flags.insert(.command) }
        if carbon & shiftKey != 0 { flags.insert(.shift) }
        if carbon & optionKey != 0 { flags.insert(.option) }
        if carbon & controlKey != 0 { flags.insert(.control) }
        return flags
    }

    /// Combinations the system always takes (app switcher, force quit, lock screen, log out).
    static let reserved: [KeyboardShortcut: String] = [
        KeyboardShortcut(keyCode: UInt16(kVK_Tab), modifiers: [.command]): "App-Umschalter",
        KeyboardShortcut(keyCode: UInt16(kVK_Tab), modifiers: [.command, .shift]): "App-Umschalter",
        KeyboardShortcut(keyCode: UInt16(kVK_Escape), modifiers: [.command, .option]): "Sofort beenden",
        KeyboardShortcut(keyCode: UInt16(kVK_ANSI_Q), modifiers: [.command, .control]): "Bildschirm sperren",
        KeyboardShortcut(keyCode: UInt16(kVK_ANSI_Q), modifiers: [.command, .shift]): "Abmelden",
        KeyboardShortcut(keyCode: UInt16(kVK_ANSI_Q), modifiers: [.command, .shift, .option]): "Abmelden",
    ]
}

/// Key equivalents of the app's menus ("Einsetzen" ⌘V …), for the recorder's conflict check.
@MainActor
enum MenuShortcuts {
    struct Entry: Equatable {
        var title: String
        var shortcut: KeyboardShortcut
    }

    /// Tag of hidden main menu items the user never sees (⌘H "Ablage ausblenden", ⌘W "Schließen"). They only
    /// act in Ablage's own windows while Ablage is active, never in the panel, so they are no conflict and
    /// their names would mean nothing to the user.
    static let keyOnlyTag = 0x4B4F // "KO"

    static func entries(in menu: NSMenu?, layout: KeyboardLayout) -> [Entry] {
        guard let menu else { return [] }
        var result: [Entry] = []
        for item in menu.items {
            if let submenu = item.submenu { result += entries(in: submenu, layout: layout) }
            let key = item.keyEquivalent
            guard !key.isEmpty, item.tag != keyOnlyTag else { continue }
            var flags = item.keyEquivalentModifierMask.intersection(KeyboardShortcut.relevantModifiers)
            if key != key.lowercased() { flags.insert(.shift) }
            guard let code = layout.keyCode(for: key.lowercased()) else { continue }
            let title = item.title.trimmingCharacters(in: CharacterSet(charactersIn: "…").union(.whitespaces))
            result.append(Entry(title: title, shortcut: KeyboardShortcut(keyCode: code, modifiers: flags)))
        }
        return result
    }
}
