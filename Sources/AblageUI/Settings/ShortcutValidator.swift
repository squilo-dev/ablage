import AblageCore
import AppKit
import Carbon.HIToolbox

/// Result of checking a recorded shortcut.
public enum ShortcutCheck: Equatable, Sendable {
    case ok
    /// Saved, but the user should know something (e.g. macOS uses the combination too).
    case warning(String)
    /// Not saved.
    case rejected(String)
}

/// Conflict rules for the recorder (SPEC §8, Paste 7.1 behaviour): other Ablage shortcuts, the fixed panel keys
/// and menu commands are refused; system-wide shortcuts only produce a warning.
@MainActor
struct ShortcutValidator {
    /// Key equivalents of the app's menus.
    var menuEntries: [MenuShortcuts.Entry]
    /// Enabled system-wide shortcuts (`CopySymbolicHotKeys`).
    var systemShortcuts: Set<KeyboardShortcut>
    var layout: KeyboardLayout

    /// Where system shortcuts are changed.
    static let systemSettingsHint = "Ändern unter Systemeinstellungen > Tastatur > Tastaturkurzbefehle."

    /// Validator for the running app: main menu, system shortcuts and keyboard layout of this moment.
    static func live() -> ShortcutValidator {
        let layout = KeyboardLayout.current
        return ShortcutValidator(
            menuEntries: MenuShortcuts.entries(in: NSApp.mainMenu, layout: layout),
            systemShortcuts: SystemShortcuts.symbolicHotKeys(),
            layout: layout
        )
    }

    func check(
        _ shortcut: KeyboardShortcut,
        for action: ShortcutAction,
        current: (ShortcutAction) -> KeyboardShortcut?
    ) -> ShortcutCheck {
        let flags = shortcut.modifierFlags
        let keys = layout.displayString(for: shortcut)
        let hasStrongModifier = !flags.intersection([.command, .control, .option]).isEmpty
        if !hasStrongModifier, !KeyboardLayout.functionKeys.contains(Int(shortcut.keyCode)) {
            return .rejected("Das Kürzel braucht ⌘, ⌃ oder ⌥.")
        }
        if let name = SystemShortcuts.reserved[shortcut] {
            return .rejected("\(keys) ist von macOS reserviert (\(name)).")
        }
        if let other = ShortcutAction.allCases.first(where: { $0 != action && current($0) == shortcut }) {
            return .rejected("\(keys) ist schon für „\(other.displayName)“ vergeben.")
        }
        if let name = Self.panelCommandName(for: shortcut, layout: layout) {
            return .rejected("\(keys) ist in der Ablage schon belegt: „\(name)“.")
        }
        if let entry = menuEntries.first(where: { $0.shortcut == shortcut }) {
            return .rejected("\(keys) ist schon belegt durch den Menübefehl „\(entry.title)“.")
        }
        if systemShortcuts.contains(shortcut) {
            return .warning(HotKeyCenter.message(for: .usedBySystem, keys: keys) + " " + Self.systemSettingsHint)
        }
        // A global hot key takes the combination away from every app.
        let isGlobal = HotKeyCenter.globalActions.contains(action)
        let isNamedKey = KeyboardLayout.namedKeys.contains(Int(shortcut.keyCode))
        if isGlobal, !isNamedKey, flags == [.command] {
            return .warning("Viele Apps nutzen \(keys) selbst. Als globales Kürzel kommt es dort nicht mehr an.")
        }
        if isGlobal, !isNamedKey, flags.intersection([.command, .control]).isEmpty {
            return .warning("Mit \(keys) lässt sich das Sonderzeichen dieser Taste in keiner App mehr tippen.")
        }
        return .ok
    }

    /// Name of the fixed panel command that `shortcut` triggers (SPEC §5 key table), if any. The panel matches
    /// fixed keys by the letter of the current layout, so the recorded (positional) key is translated the same way.
    static func panelCommandName(for shortcut: KeyboardShortcut, layout: KeyboardLayout = .ansi) -> String? {
        for focus in [PanelTextFocus.none, .search] {
            let context = PanelKeyContext(textFocus: focus, openPanel: nil, nextList: nil, previousList: nil)
            let command = PanelKeyRouter.command(
                keyCode: shortcut.keyCode, modifiers: shortcut.modifierFlags, characters: nil, context: context,
                layoutKeyCode: layout.usKeyCode(for: shortcut.keyCode)
            )
            if let command, let name = name(of: command) { return name }
        }
        return nil
    }

    /// German name of a fixed panel command. Written without an exhaustive switch, so panel commands added
    /// later still count as taken ("Ablage-Befehl").
    static func name(of command: PanelCommand) -> String? {
        if case .type = command { return nil }
        if [.nextList, .previousList, .togglePanel].contains(command) { return nil }
        if case .move = command { return "Auswahl bewegen" }
        if case .extend = command { return "Auswahl erweitern" }
        if case .paste(let plainText) = command { return plainText ? "Als reinen Text einfügen" : "Einfügen" }
        if case .textEdit(let edit) = command {
            let names: [(TextEditAction, String)] = [
                (.selectAll, "Alles auswählen"), (.copy, "Kopieren"), (.paste, "Einsetzen"),
                (.cut, "Ausschneiden"), (.undo, "Widerrufen"), (.redo, "Wiederholen"),
            ]
            return names.first { $0.0 == edit }?.1 ?? "Textbearbeitung"
        }
        let names: [(PanelCommand, String)] = [
            (.selectFirst, "Erster Eintrag"), (.selectLast, "Letzter Eintrag"), (.selectAll, "Alles auswählen"),
            (.copy, "Kopieren"), (.preview, "Vorschau"), (.open, "Öffnen"), (.rename, "Umbenennen"),
            (.edit, "Bearbeiten"), (.newItem, "Neuer Texteintrag"), (.delete, "Löschen"), (.undo, "Widerrufen"),
            (.find, "Suchen"), (.toggleSearchFocus, "Suche und Ergebnisse"), (.focusResults, "Suche und Ergebnisse"),
            (.revealInList, "Im Verlauf oder Pinboard zeigen"), (.newPinboard, "Neues Pinboard"),
            (.togglePause, "Pausieren"), (.settings, "Einstellungen"), (.escape, "Schließen"),
        ]
        return names.first { $0.0 == command }?.1 ?? "Ablage-Befehl"
    }
}
