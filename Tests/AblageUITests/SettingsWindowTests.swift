import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import AblageCore
@testable import AblageUI

/// Settings: shortcut rules, recorder, confirmations, login item, import and stats (no system dialogs,
/// no real login item, no hot keys).
@Suite("Einstellungen")
@MainActor
struct SettingsWindowTests {
    private func shortcut(_ key: Int, _ modifiers: NSEvent.ModifierFlags) -> KeyboardShortcut {
        KeyboardShortcut(keyCode: UInt16(key), modifiers: modifiers)
    }

    private func validator(
        menu: [MenuShortcuts.Entry] = [], system: Set<KeyboardShortcut> = []
    ) -> ShortcutValidator {
        ShortcutValidator(menuEntries: menu, systemShortcuts: system, layout: .ansi)
    }

    /// A model over a fresh store with fakes for every system dependency.
    private func makeModel() throws -> (SettingsModel, FakeLoginItem, TempDir) {
        let (context, dir) = try makeContext()
        let login = FakeLoginItem(status: .disabled)
        let model = SettingsModel(context: context, hotKeys: nil, loginItem: login)
        model.makeValidator = { [self] in validator() }
        model.layout = .ansi
        model.recorder.installsMonitor = false
        return (model, login, dir)
    }

    private func insert(_ text: String, into store: ItemStore, daysAgo: Double, pinboard: PinboardID? = nil) throws -> ItemID {
        let date = Date().addingTimeInterval(-daysAgo * 86_400)
        let snapshot = PasteboardSnapshot(items: [
            PasteboardSnapshot.Item(representations: [.init(type: PasteboardTypes.utf8PlainText, data: Data(text.utf8))]),
        ])
        let options = InsertOptions(createdAt: date, lastCopiedAt: date, pinboardID: pinboard)
        return try store.insert(try store.preparer.prepareNow(snapshot), options: options).item.id
    }

    // MARK: Conflict rules

    @Test func requiresAStrongModifier() {
        let check = validator()
        let none: (ShortcutAction) -> KeyboardShortcut? = { _ in nil }
        #expect(check.check(shortcut(kVK_ANSI_V, []), for: .openPanel, current: none)
            == .rejected("Das Kürzel braucht ⌘, ⌃ oder ⌥."))
        #expect(check.check(shortcut(kVK_ANSI_V, [.shift]), for: .openPanel, current: none)
            == .rejected("Das Kürzel braucht ⌘, ⌃ oder ⌥."))
        #expect(check.check(shortcut(kVK_F5, []), for: .openPanel, current: none) == .ok)
        #expect(check.check(shortcut(kVK_ANSI_V, [.option, .command]), for: .openPanel, current: none) == .ok)
        #expect(check.check(shortcut(kVK_ANSI_V, [.control, .option]), for: .openPanel, current: none) == .ok)
    }

    @Test func warnsWhenAGlobalShortcutTakesAppKeys() {
        let none: (ShortcutAction) -> KeyboardShortcut? = { _ in nil }
        let check = validator()
        #expect(check.check(shortcut(kVK_ANSI_S, [.command]), for: .openPanel, current: none)
            == .warning("Viele Apps nutzen ⌘S selbst. Als globales Kürzel kommt es dort nicht mehr an."))
        #expect(check.check(shortcut(kVK_ANSI_V, [.option]), for: .openPanel, current: none)
            == .warning("Mit ⌥V lässt sich das Sonderzeichen dieser Taste in keiner App mehr tippen."))
        #expect(check.check(shortcut(kVK_ANSI_V, [.option, .shift]), for: .openPanel, current: none)
            == .warning("Mit ⌥⇧V lässt sich das Sonderzeichen dieser Taste in keiner App mehr tippen."))
        // Panel shortcuts only act inside the panel.
        #expect(check.check(shortcut(kVK_ANSI_S, [.command]), for: .nextList, current: none) == .ok)
        #expect(check.check(shortcut(kVK_ANSI_V, [.option]), for: .nextList, current: none) == .ok)
        #expect(check.check(shortcut(kVK_RightArrow, [.option]), for: .openPanel, current: none) == .ok)
        #expect(check.check(.openPanelDefault, for: .openPanel, current: none) == .ok)
    }

    @Test func rejectsOtherAblageShortcuts() {
        let current: (ShortcutAction) -> KeyboardShortcut? = { $0.defaultShortcut }
        let check = validator()
        #expect(check.check(.openPanelDefault, for: .nextList, current: current)
            == .rejected("⇧⌘V ist schon für „Ablage öffnen“ vergeben."))
        #expect(check.check(.previousListDefault, for: .nextList, current: current)
            == .rejected("⌘← ist schon für „Vorheriges Pinboard“ vergeben."))
        // The action's own shortcut is not a conflict.
        #expect(check.check(.nextListDefault, for: .nextList, current: current) == .ok)
    }

    @Test func rejectsFixedPanelKeys() {
        let none: (ShortcutAction) -> KeyboardShortcut? = { _ in nil }
        let check = validator()
        #expect(check.check(shortcut(kVK_ANSI_C, [.command]), for: .nextList, current: none)
            == .rejected("⌘C ist in der Ablage schon belegt: „Kopieren“."))
        #expect(check.check(shortcut(kVK_ANSI_T, [.command]), for: .openPanel, current: none)
            == .rejected("⌘T ist in der Ablage schon belegt: „Pausieren“."))
        #expect(check.check(shortcut(kVK_UpArrow, [.command]), for: .previousList, current: none)
            == .rejected("⌘↑ ist in der Ablage schon belegt: „Erster Eintrag“."))
        #expect(check.check(shortcut(kVK_ANSI_N, [.command, .shift]), for: .nextList, current: none)
            == .rejected("⇧⌘N ist in der Ablage schon belegt: „Neues Pinboard“."))
        // ⌘V and ⌘X only exist in the search field.
        #expect(check.check(shortcut(kVK_ANSI_X, [.command]), for: .nextList, current: none)
            == .rejected("⌘X ist in der Ablage schon belegt: „Ausschneiden“."))
        // ⌘G opens the current list, the history or the pinboard, so its name says both.
        #expect(check.check(shortcut(kVK_ANSI_G, [.command]), for: .nextList, current: none)
            == .rejected("⌘G ist in der Ablage schon belegt: „Im Verlauf oder Pinboard zeigen“."))
        #expect(ShortcutValidator.panelCommandName(for: shortcut(kVK_ANSI_B, [.command, .option])) == nil)
    }

    @Test func rejectsMenuCommandsAndReservedKeys() {
        let none: (ShortcutAction) -> KeyboardShortcut? = { _ in nil }
        let quit = MenuShortcuts.Entry(title: "Ablage beenden", shortcut: shortcut(kVK_ANSI_Q, [.command]))
        let check = validator(menu: [quit])
        #expect(check.check(shortcut(kVK_ANSI_Q, [.command]), for: .openPanel, current: none)
            == .rejected("⌘Q ist schon belegt durch den Menübefehl „Ablage beenden“."))
        #expect(check.check(shortcut(kVK_Tab, [.command]), for: .openPanel, current: none)
            == .rejected("⌘⇥ ist von macOS reserviert (App-Umschalter)."))
    }

    @Test func warnsAboutSystemShortcuts() {
        let none: (ShortcutAction) -> KeyboardShortcut? = { _ in nil }
        let screenshot = shortcut(kVK_ANSI_4, [.command, .shift])
        let result = validator(system: [screenshot]).check(screenshot, for: .openPanel, current: none)
        guard case .warning(let text) = result else {
            Issue.record("expected a warning, got \(result)")
            return
        }
        #expect(text.hasPrefix("macOS nutzt ⇧⌘4 schon systemweit"))
        #expect(text.contains("Systemeinstellungen > Tastatur > Tastaturkurzbefehle"))
    }

    /// Rejections named commands of the hidden main menu ("Im Dock ablegen", "Ablage ausblenden",
    /// "Schließen") that the user never sees and that never act in the panel.
    @Test func hiddenMenuCommandsAreNoConflicts() {
        let entries = MenuShortcuts.entries(in: MainMenu.make(app: nil), layout: .ansi)
        #expect(entries.map(\.title) == [
            "Einstellungen", "Ablage beenden", "Widerrufen", "Wiederholen", "Ausschneiden", "Kopieren", "Einsetzen",
            "Alles auswählen",
        ])
        let check = validator(menu: entries)
        let none: (ShortcutAction) -> KeyboardShortcut? = { _ in nil }
        for key in [kVK_ANSI_M, kVK_ANSI_H, kVK_ANSI_W] {
            #expect(check.check(shortcut(key, [.command]), for: .nextList, current: none) == .ok)
        }
        // The status menu shows "Ablage beenden ⌘Q", so that one stays taken.
        #expect(check.check(shortcut(kVK_ANSI_Q, [.command]), for: .nextList, current: none)
            == .rejected("⌘Q ist schon belegt durch den Menübefehl „Ablage beenden“."))
        // No Ablage window can be miniaturized, so the menu has no "Im Dock ablegen".
        #expect(!entries.contains { $0.shortcut == shortcut(kVK_ANSI_M, [.command]) })
    }

    @Test func menuEntriesFromKeyEquivalents() {
        let menu = NSMenu()
        let sub = NSMenu()
        sub.addItem(NSMenuItem(title: "Einsetzen", action: nil, keyEquivalent: "v"))
        let redo = NSMenuItem(title: "Wiederholen", action: nil, keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command]
        sub.addItem(redo)
        let left = NSMenuItem(title: "Zurück", action: nil, keyEquivalent: String(UnicodeScalar(UInt16(NSLeftArrowFunctionKey))!))
        left.keyEquivalentModifierMask = [.command, .option]
        sub.addItem(left)
        sub.addItem(NSMenuItem(title: "Einstellungen…", action: nil, keyEquivalent: ","))
        sub.addItem(NSMenuItem(title: "Ohne Kürzel", action: nil, keyEquivalent: ""))
        let holder = NSMenuItem(title: "Bearbeiten", action: nil, keyEquivalent: "")
        holder.submenu = sub
        menu.addItem(holder)

        let entries = MenuShortcuts.entries(in: menu, layout: .ansi)
        #expect(entries == [
            .init(title: "Einsetzen", shortcut: shortcut(kVK_ANSI_V, [.command])),
            .init(title: "Wiederholen", shortcut: shortcut(kVK_ANSI_Z, [.command, .shift])),
            .init(title: "Zurück", shortcut: shortcut(kVK_LeftArrow, [.command, .option])),
            .init(title: "Einstellungen", shortcut: shortcut(kVK_ANSI_Comma, [.command])),
        ])
    }

    @Test func layoutAwareKeyNames() {
        #expect(KeyboardLayout.ansi.displayString(for: .openPanelDefault) == "⇧⌘V")
        #expect(KeyboardLayout.ansi.displayString(for: .nextListDefault) == "⌘→")
        // German layout: the key at the US "Y" position types "z".
        let german = KeyboardLayout(character: { code in
            switch Int(code) {
            case kVK_ANSI_Y: "z"
            case kVK_ANSI_Z: "y"
            case kVK_ANSI_Minus: "ß"
            default: KeyboardLayout.ansi.character(code)
            }
        })
        #expect(german.displayString(for: shortcut(kVK_ANSI_Y, [.option, .command])) == "⌥⌘Z")
        #expect(german.displayString(for: shortcut(kVK_ANSI_Minus, [.control])) == "⌃ß")
        #expect(german.keyCode(for: "z") == UInt16(kVK_ANSI_Y))
        #expect(german.displayString(for: shortcut(kVK_Space, [.control])) == "⌃Leertaste")
        // Status menu key equivalents follow the layout too.
        #expect(StatusItemController.menuKey(for: shortcut(kVK_ANSI_Y, [.command]), layout: german) == "z")
        #expect(StatusItemController.menuKey(for: .openPanelDefault, layout: german) == "v")
        #expect(StatusItemController.menuKey(for: .nextListDefault, layout: german)
            == String(UnicodeScalar(NSRightArrowFunctionKey)!))
    }

    /// F13 and higher showed as "#105".
    @Test func functionKeysAboveF12() {
        let f13 = shortcut(kVK_F13, [])
        #expect(KeyboardLayout.ansi.displayString(for: f13) == "F13")
        #expect(KeyboardLayout.ansi.displayString(for: shortcut(kVK_F20, [.control])) == "⌃F20")
        #expect(validator().check(f13, for: .openPanel, current: { _ in nil }) == .ok)
        // The status menu shows the key next to "Ablage öffnen".
        #expect(StatusItemController.menuKey(for: f13) == String(UnicodeScalar(UInt16(NSF13FunctionKey))!))
        #expect(StatusItemController.menuKey(for: shortcut(kVK_F1, [.command])) == String(UnicodeScalar(UInt16(NSF1FunctionKey))!))
        // Menu key equivalents with F-keys are found for the conflict check.
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Test", action: nil, keyEquivalent: String(UnicodeScalar(UInt16(NSF13FunctionKey))!)))
        #expect(MenuShortcuts.entries(in: menu, layout: .ansi).map(\.shortcut) == [shortcut(kVK_F13, [.command])])
    }

    @Test func systemModifierConversion() {
        #expect(SystemShortcuts.modifierFlags(carbon: cmdKey | shiftKey) == [.command, .shift])
        #expect(SystemShortcuts.modifierFlags(carbon: optionKey | controlKey | 0x800000) == [.option, .control])
    }

    // MARK: Recorder

    private func keyEvent(_ key: Int, _ modifiers: NSEvent.ModifierFlags = [], type: NSEvent.EventType = .keyDown) -> NSEvent {
        NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(key)
        )!
    }

    @Test func recorderResults() {
        let recorder = ShortcutRecorder()
        recorder.installsMonitor = false
        var results: [(ShortcutAction, ShortcutRecorder.Result)] = []
        var started = 0, stopped = 0
        recorder.onFinish = { results.append(($0, $1)) }
        recorder.onStart = { started += 1 }
        recorder.onStop = { stopped += 1 }

        #expect(recorder.handle(keyEvent(kVK_ANSI_V, [.command])) == false) // idle: events pass

        recorder.start(.openPanel)
        #expect(recorder.handle(keyEvent(kVK_Shift, [.shift, .command], type: .flagsChanged)))
        #expect(recorder.heldModifiers == [.shift, .command])
        #expect(recorder.handle(keyEvent(kVK_ANSI_B, [.shift, .command])))
        #expect(!recorder.isRecording)

        recorder.start(.nextList)
        _ = recorder.handle(keyEvent(kVK_Escape))
        recorder.start(.previousList)
        _ = recorder.handle(keyEvent(kVK_Delete))

        #expect(results.map(\.0) == [.openPanel, .nextList, .previousList])
        #expect(results.map(\.1) == [.shortcut(shortcut(kVK_ANSI_B, [.shift, .command])), .cancelled, .cleared])
        #expect(started == 3 && stopped == 3)
    }

    @Test func recorderToggleAndClickCancel() {
        let recorder = ShortcutRecorder()
        recorder.installsMonitor = false
        var results: [ShortcutRecorder.Result] = []
        recorder.onFinish = { results.append($1) }

        recorder.toggle(.openPanel)
        #expect(recorder.action == .openPanel)
        recorder.toggle(.openPanel)
        #expect(recorder.action == nil)

        // A click ends the recording on mouse down; the button action on mouse up must not restart it.
        recorder.toggle(.nextList)
        let click = NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1
        )!
        #expect(recorder.handle(click) == false)
        recorder.toggle(.nextList)
        #expect(recorder.action == nil)
        // Clicking another field starts that one.
        recorder.toggle(.nextList)
        recorder.toggle(.previousList)
        #expect(recorder.action == .previousList)
        recorder.cancel()
        #expect(results == [.cancelled, .cancelled, .cancelled, .cancelled])
    }

    /// The x ("Abbrechen") while recording removed the shortcut. Mouse down ends the recording before the
    /// button acts on mouse up, so the button saw "not recording" and ran "Kürzel entfernen".
    @Test func cancelButtonWhileRecordingKeepsTheShortcut() throws {
        let (model, _, dir) = try makeModel()
        let prefs = model.context.preferences
        let click = NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1
        )!

        model.toggleRecording(.openPanel)
        #expect(model.recorder.handle(click) == false)  // mouse down: recording ends, the click goes on
        model.clearButtonClicked(.openPanel)             // mouse up: the x button's action
        #expect(prefs.openPanelShortcut == .openPanelDefault)
        #expect(model.shortcutNotices[.openPanel] == nil)
        #expect(!model.recorder.isRecording)

        // Without a click that ended a recording (keyboard, VoiceOver) the x cancels a running recording too.
        model.toggleRecording(.nextList)
        model.clearButtonClicked(.nextList)
        #expect(!model.recorder.isRecording)
        #expect(prefs.nextListShortcut == .nextListDefault)

        // While recording one field, the x of another field removes that field's shortcut.
        model.toggleRecording(.nextList)
        _ = model.recorder.handle(click)
        model.clearButtonClicked(.previousList)
        #expect(prefs.previousListShortcut == nil)
        #expect(prefs.nextListShortcut == .nextListDefault)

        // Not recording: the x removes the shortcut.
        model.clearButtonClicked(.openPanel)
        #expect(prefs.openPanelShortcut == nil)
        _ = dir
    }

    // MARK: Shortcuts in the model

    @Test func recordingUpdatesPreferences() throws {
        let (model, _, dir) = try makeModel()
        let prefs = model.context.preferences

        model.toggleRecording(.openPanel)
        _ = model.recorder.handle(keyEvent(kVK_ANSI_B, [.option, .command]))
        #expect(prefs.openPanelShortcut == shortcut(kVK_ANSI_B, [.option, .command]))
        #expect(model.shortcutNotices[.openPanel] == nil)
        #expect(model.shortcutText(for: .openPanel) == "⌥⌘B")

        // Rejected: the old value stays, the row shows why.
        model.toggleRecording(.nextList)
        _ = model.recorder.handle(keyEvent(kVK_ANSI_C, [.command]))
        #expect(prefs.nextListShortcut == .nextListDefault)
        #expect(model.shortcutNotices[.nextList] == .error("⌘C ist in der Ablage schon belegt: „Kopieren“."))

        // Warning: saved anyway.
        let system = shortcut(kVK_ANSI_D, [.control, .command])
        model.makeValidator = { ShortcutValidator(menuEntries: [], systemShortcuts: [system], layout: .ansi) }
        model.toggleRecording(.nextList)
        _ = model.recorder.handle(keyEvent(kVK_ANSI_D, [.control, .command]))
        #expect(prefs.nextListShortcut == system)
        if case .warning = model.shortcutNotices[.nextList] {} else { Issue.record("expected warning") }

        // Cleared with ⌫ and with the x button.
        model.toggleRecording(.openPanel)
        _ = model.recorder.handle(keyEvent(kVK_Delete))
        #expect(prefs.openPanelShortcut == nil)
        #expect(model.shortcutText(for: .openPanel) == nil)
        #expect(model.shortcutNotices[.openPanel]
            == .info("Ohne Kürzel öffnet sich die Ablage nur über das Menüleistensymbol."))
        model.clearShortcut(.previousList)
        #expect(prefs.previousListShortcut == nil)
        _ = dir
    }

    @Test func resetShortcutsAsksFirst() async throws {
        let (model, _, dir) = try makeModel()
        let prefs = model.context.preferences
        prefs.openPanelShortcut = nil
        prefs.nextListShortcut = shortcut(kVK_ANSI_K, [.command, .option])
        var asked: [SettingsConfirmation] = []

        model.confirm = { asked.append($0); return false }
        await model.resetShortcuts()
        #expect(prefs.openPanelShortcut == nil)

        model.confirm = { asked.append($0); return true }
        await model.resetShortcuts()
        #expect(asked == [.resetShortcuts, .resetShortcuts])
        for action in ShortcutAction.allCases { #expect(prefs.shortcut(for: action) == action.defaultShortcut) }
        _ = dir
    }

    @Test func registrationFailures() throws {
        let (model, _, dir) = try makeModel()
        #expect(model.registrationFailure(for: .openPanel) == nil)
        #expect(!model.hotKeysDisabled)

        let disabled = SettingsModel(context: model.context, hotKeys: HotKeyCenter(disabled: true), loginItem: FakeLoginItem())
        #expect(disabled.hotKeysDisabled)
        #expect(disabled.registrationFailure(for: .openPanel) == nil)
        _ = dir
    }

    /// Another app's hot key cannot be detected, but whether Paste (⇧⌘V by default) is running can.
    @Test func runningPasteIsReported() throws {
        #expect(KnownHotKeyApps.running(bundleIDs: ["com.apple.finder", "com.wiheads.paste-setapp"]) == "Paste")
        #expect(KnownHotKeyApps.running(bundleIDs: ["com.wiheads.paste"]) == "Paste")
        #expect(KnownHotKeyApps.running(bundleIDs: ["com.apple.finder", "local.ablage"]) == nil)

        let (model, _, dir) = try makeModel()
        var running: String? = "Paste"
        model.findRunningHotKeyApp = { running }
        model.refreshStatus()
        #expect(model.registrationNotice(for: .openPanel)
            == .warning("Paste läuft noch. Nutzt Paste auch ⇧⌘V, öffnet das Kürzel eventuell Paste statt der Ablage."))
        // Only the global shortcut, and only while it is set.
        #expect(model.registrationNotice(for: .nextList) == nil)
        model.clearShortcut(.openPanel)
        #expect(model.registrationNotice(for: .openPanel) == nil)
        model.context.preferences.openPanelShortcut = .openPanelDefault
        // Paste quit: the next refresh removes the hint.
        running = nil
        model.refreshStatus()
        #expect(model.registrationNotice(for: .openPanel) == nil)

        // A detected problem comes first; with hot keys switched off nothing is said about Paste.
        let center = HotKeyCenter(disabled: true)
        let settings = SettingsModel(context: model.context, hotKeys: center, loginItem: FakeLoginItem())
        settings.findRunningHotKeyApp = { "Paste" }
        settings.refreshStatus()
        #expect(settings.registrationNotice(for: .openPanel) == nil)
        center.update(from: model.context.preferences)
        center.problems[.openPanel] = .notRegistered(OSStatus(eventHotKeyExistsErr))
        if case .error = settings.registrationNotice(for: .openPanel) {} else { Issue.record("problem first") }
        _ = dir
    }

    /// A failed `RegisterEventHotKey` was reported as "vermutlich von einer anderen App", but it only fails
    /// inside this process; a conflict with another app is not detectable. What is detectable is reported.
    @Test func hotKeyProblems() throws {
        let screenshot = shortcut(kVK_ANSI_4, [.command, .shift])
        #expect(HotKeyCenter.problem(status: noErr, shortcut: .openPanelDefault, systemShortcuts: [screenshot]) == nil)
        #expect(HotKeyCenter.problem(status: noErr, shortcut: screenshot, systemShortcuts: [screenshot]) == .usedBySystem)
        #expect(HotKeyCenter.problem(status: noErr, shortcut: shortcut(kVK_Tab, [.command]), systemShortcuts: [])
            == .usedBySystem)
        let exists = OSStatus(eventHotKeyExistsErr)
        #expect(HotKeyCenter.problem(status: exists, shortcut: .openPanelDefault, systemShortcuts: []) == .notRegistered(exists))
        #expect(HotKeyCenter.message(for: .notRegistered(exists), keys: "⇧⌘V")
            == "⇧⌘V lässt sich nicht als globales Kürzel einrichten.")
        #expect(!HotKeyCenter.message(for: .notRegistered(exists), keys: "⇧⌘V").contains("andere App"))

        // Settings: the row explains the consequence; a system shortcut gives the same text as the recorder.
        let (model, _, dir) = try makeModel()
        let center = HotKeyCenter(disabled: true) // never registers a real hot key in tests
        let settings = SettingsModel(context: model.context, hotKeys: center, loginItem: FakeLoginItem())
        settings.makeValidator = { [self] in validator(system: [screenshot]) }
        settings.recorder.installsMonitor = false
        center.update(from: model.context.preferences)
        center.problems[.openPanel] = .notRegistered(exists)
        let keys = KeyboardLayout.current.displayString(for: .openPanelDefault)
        #expect(settings.registrationNotice(for: .openPanel)
            == .error("\(keys) lässt sich nicht als globales Kürzel einrichten. Die Ablage öffnet sich dann nur über das Menüleistensymbol."))
        #expect(center.failureMessage(for: .openPanel) == "\(keys) lässt sich nicht als globales Kürzel einrichten.")
        // Recording another field suspends the hot keys; the problem of "Ablage öffnen" stays visible.
        settings.toggleRecording(.nextList)
        #expect(center.isSuspended)
        #expect(settings.registrationNotice(for: .openPanel) != nil)
        settings.recorder.cancel()

        settings.toggleRecording(.openPanel)
        _ = settings.recorder.handle(keyEvent(kVK_ANSI_4, [.command, .shift]))
        center.update(from: model.context.preferences)
        center.problems[.openPanel] = .usedBySystem
        let screenshotKeys = KeyboardLayout.current.displayString(for: screenshot)
        let expected = ShortcutNotice.warning("macOS nutzt \(screenshotKeys) schon systemweit, das Kürzel greift eventuell "
            + "nicht. Ändern unter Systemeinstellungen > Tastatur > Tastaturkurzbefehle.")
        #expect(settings.registrationNotice(for: .openPanel) == expected)
        // The recorder said the same (ANSI names in the validator match the US layout here), so it is shown once.
        if screenshotKeys == "⇧⌘4" {
            #expect(settings.shortcutNotices[.openPanel] == expected)
            #expect(settings.recordingNotice(for: .openPanel) == nil)
        }
        _ = dir
    }

    // MARK: Allgemein

    @Test func confirmationTexts() {
        #expect(SettingsConfirmation.eraseHistory.title == "Verlauf wirklich löschen?")
        #expect(SettingsConfirmation.eraseHistory.message
            == "Angeheftete Einträge und Pinboards bleiben erhalten. Das kann nicht rückgängig gemacht werden.")
        #expect(SettingsConfirmation.eraseHistory.confirmTitle == "Verlauf löschen")
        let reduce = SettingsConfirmation.reduceRetention(.week, affected: 1234)
        #expect(reduce.title == "Einträge älter als 1 Woche löschen?")
        #expect(reduce.message.hasPrefix("1.234 Einträge im Verlauf sind älter. Angeheftete Einträge"))
        #expect(SettingsConfirmation.reduceRetention(.day, affected: 1).message.hasPrefix("1 Eintrag im Verlauf ist älter."))
        #expect(SettingsConfirmation.resetShortcuts.isDestructive == false)
        #expect(SettingsConfirmation.eraseHistory.isDestructive)

        let alert = SettingsWindowController.makeAlert(for: .eraseHistory)
        #expect(alert.buttons.map(\.title) == ["Verlauf löschen", "Abbrechen"])
        #expect(alert.buttons[0].hasDestructiveAction)
    }

    /// NSAlert's text style font hyphenated "blei-ben". The informative text uses the plain system font of
    /// the same size, and the alert is laid out again so the field fits the text.
    @Test func confirmationAlertsDoNotHyphenate() throws {
        let confirmations: [SettingsConfirmation] = [.eraseHistory, .reduceRetention(.week, affected: 1234), .resetShortcuts]
        for confirmation in confirmations {
            let alert = SettingsWindowController.makeAlert(for: confirmation)
            alert.layout()
            let field = try #require(NSAlert.informativeField(in: alert.window.contentView, text: confirmation.message))
            #expect(field.stringValue == confirmation.message)
            let text = field.attributedStringValue
            text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, _, _ in
                let font = value as? NSFont
                let usage = font?.fontDescriptor.fontAttributes[NSFontDescriptor.AttributeName("NSCTFontUIUsageAttribute")]
                #expect((usage as? String)?.contains("TextStyle") != true, "text style fonts hyphenate")
                #expect(font?.pointSize == NSFont.systemFontSize)
            }
            // The field is tall enough for the unhyphenated text.
            let needed = text.boundingRect(
                with: CGSize(width: field.frame.width - 4, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            ).height
            #expect(field.frame.height + 1 >= needed)
        }
    }

    @Test func loweringRetentionAsksAndPurges() async throws {
        let (model, _, dir) = try makeModel()
        let store = model.context.store
        let prefs = model.context.preferences
        let board = try store.createPinboard(name: "Arbeit", color: .blue)
        _ = try insert("neu", into: store, daysAgo: 0.1)
        let old = try insert("alt", into: store, daysAgo: 10)
        let pinnedOld = try insert("alt angeheftet", into: store, daysAgo: 12, pinboard: board.id)
        #expect(prefs.retention == .month)

        var asked: [SettingsConfirmation] = []
        model.confirm = { asked.append($0); return false }
        let revision = model.retentionPickerRevision
        await model.requestRetention(.week)
        #expect(asked == [.reduceRetention(.week, affected: 2)])
        #expect(prefs.retention == .month)
        #expect(model.retentionPickerRevision == revision + 1)
        #expect(store.item(old) != nil)

        model.confirm = { asked.append($0); return true }
        await model.requestRetention(.week)
        #expect(prefs.retention == .week)
        #expect(store.item(old) == nil)
        #expect(store.item(pinnedOld)?.inHistory == false)
        #expect(store.item(pinnedOld)?.pinboardID == board.id)
        #expect(store.count(in: .history) == 1)

        // Longer periods and periods without older items do not ask.
        asked.removeAll()
        await model.requestRetention(.forever)
        await model.requestRetention(.day)
        #expect(asked.isEmpty)
        #expect(prefs.retention == .day)
        _ = dir
    }

    @Test func eraseHistoryKeepsPinnedItems() async throws {
        let (model, _, dir) = try makeModel()
        let store = model.context.store
        let board = try store.createPinboard(name: "Uni", color: .green)
        _ = try insert("eins", into: store, daysAgo: 1)
        let pinned = try insert("zwei", into: store, daysAgo: 1, pinboard: board.id)

        model.confirm = { _ in false }
        await model.eraseHistory()
        #expect(store.count(in: .history) == 2)

        model.confirm = { $0 == .eraseHistory }
        await model.eraseHistory()
        #expect(store.count(in: .history) == 0)
        #expect(store.itemIDs(in: .pinboard(board.id)) == [pinned])
        #expect(model.actionError == nil)
        _ = dir
    }

    @Test func launchAtLogin() throws {
        let (model, login, dir) = try makeModel()
        let prefs = model.context.preferences
        #expect(model.loginItemStatus == .disabled)

        model.setLaunchAtLogin(true)
        #expect(model.loginItemStatus == .enabled)
        #expect(prefs.launchAtLogin)

        model.setLaunchAtLogin(false)
        login.statusAfterEnabling = .requiresApproval
        model.setLaunchAtLogin(true)
        #expect(model.loginItemStatus == .requiresApproval)
        #expect(model.loginItemStatus.isRegistered)

        login.error = LoginItemError.unavailable
        model.setLaunchAtLogin(false)
        #expect(model.loginItemStatus == .requiresApproval)
        #expect(model.loginItemError == "Anmeldeobjekt nicht entfernt: Nur in der installierten App möglich.")

        // Status changed outside Ablage (System Settings): the next refresh follows it.
        login.status = .disabled
        model.refreshStatus()
        #expect(model.loginItemStatus == .disabled)
        #expect(!prefs.launchAtLogin)

        // Unavailable (no app bundle): the stored flag is left alone.
        prefs.launchAtLogin = true
        login.status = .unavailable
        model.refreshStatus()
        #expect(prefs.launchAtLogin)
        _ = dir
    }

    @Test func liveStatus() throws {
        let (model, _, dir) = try makeModel()
        var trusted = false
        model.accessibilityCheck = { trusted }
        model.refreshStatus()
        #expect(!model.accessibilityTrusted)
        trusted = true
        model.refreshStatus()
        #expect(model.accessibilityTrusted)

        #expect(model.pasteboardAccess == .allowed)
        model.context.accessStateOverride = .denied
        model.refreshStatus()
        #expect(model.pasteboardAccess == .denied)
        _ = dir
    }

    @Test func soundsExist() throws {
        let (context, dir) = try makeContext()
        for event in SoundEffects.Event.allCases {
            #expect(NSSound(named: context.sounds.soundName(for: event)) != nil)
        }
        _ = dir
    }

    // MARK: Daten

    @Test func importShowsReport() async throws {
        let (model, _, dir) = try makeModel()
        model.chooseImportFile = { nil }
        model.importer = FixtureImporter(error: PasteImportError.notImplemented)
        await model.importFromPaste()
        #expect(model.importState == .idle)

        let chosen = dir.url.appendingPathComponent("db.sqlite")
        var received: URL?
        model.chooseImportFile = { chosen }
        model.importer = RecordingImporter { url in
            received = url
            return FixtureImporter.sampleReport
        }
        await model.importFromPaste()
        #expect(received == chosen)
        #expect(model.importState == .finished(FixtureImporter.sampleReport))
        #expect(model.stats != nil)

        model.importer = FixtureImporter(error: PasteImportError.storeNotFound("/x/db.sqlite"))
        await model.runImport(at: chosen)
        #expect(model.importState == .failed("Keine Paste-Datenbank gefunden: /x/db.sqlite"))

        model.importer = FixtureImporter(error: CocoaError(.fileReadNoPermission))
        await model.runImport(at: chosen)
        guard case .failed(let message) = model.importState else {
            Issue.record("expected failure")
            return
        }
        #expect(message.hasPrefix("Import fehlgeschlagen: "))
    }

    @Test func statsAndFormatting() async throws {
        let (model, _, dir) = try makeModel()
        let store = model.context.store
        let board = try store.createPinboard(name: "Privat", color: .pink)
        _ = try insert("eins", into: store, daysAgo: 0)
        _ = try insert("zwei", into: store, daysAgo: 0, pinboard: board.id)
        await model.loadStats()
        let stats = try #require(model.stats)
        #expect(stats.itemCount == 2)
        #expect(DataSettingsView.itemBreakdown(stats) == "Verlauf 2, angeheftet 1, 1 Pinboard")
        #expect(DataSettingsView.bytes(1_500_000) == "1,5 MB")
        #expect(model.dataFolderPath.hasSuffix(dir.url.lastPathComponent))
    }

    @Test func pasteStoreLocationOnlyChecksFolders() throws {
        let home = TempDir()
        let fallback = home.url.appendingPathComponent("Library/Application Support", isDirectory: true)
        #expect(PasteStoreLocation.suggestedDirectory(home: home.url).path == fallback.path)
        let setapp = PasteStoreLocation.candidates(home: home.url)[0]
        try FileManager.default.createDirectory(at: setapp, withIntermediateDirectories: true)
        #expect(PasteStoreLocation.suggestedDirectory(home: home.url).path == setapp.path)
        #expect(setapp.lastPathComponent == "com.wiheads.paste-setapp")
    }

    @Test func aboutVersion() throws {
        let dir = TempDir()
        let contents = dir.url.appendingPathComponent("Test.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "7", "CFBundleIdentifier": "local.ablage.test"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let bundle = try #require(Bundle(url: dir.url.appendingPathComponent("Test.app")))
        #expect(AboutView.versionText(bundle: bundle) == "Version 1.0 (7)")
    }

    @Test func settingsTabsFromURL() {
        #expect(SettingsTab(urlValue: "Tastenkürzel") == .shortcuts)
        #expect(SettingsTab(urlValue: "daten") == .data)
        #expect(SettingsTab.allCases.map(\.title) == ["Allgemein", "Tastenkürzel", "Datenschutz", "Daten"])
    }
}

/// Importer that hands the chosen URL to a closure.
@MainActor
private struct RecordingImporter: PasteImporting {
    var handler: (URL) -> PasteImportReport

    func importStore(at url: URL, into store: ItemStore, dryRun: Bool) async throws -> PasteImportReport {
        handler(url)
    }
}
