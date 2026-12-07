import AppKit
import Carbon.HIToolbox
import Testing
@testable import AblageCore

@Suite("Einstellungen")
@MainActor
struct SettingsTests {
    func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let (defaults, defaultsDir) = makeDefaults()
        defer { _ = defaultsDir }
        try body(defaults)
    }

    @Test func defaultsMatchSpec() throws {
        try withDefaults { defaults in
            let prefs = Preferences(defaults: defaults)
            #expect(prefs.retention == .month)
            #expect(prefs.pasteMode == .activeApp)
            #expect(!prefs.alwaysPlainText)
            #expect(!prefs.launchAtLogin)
            #expect(prefs.showInMenuBar)
            #expect(prefs.linkPreviews)
            #expect(!prefs.showDuringScreenSharing)
            #expect(prefs.openPanelShortcut?.displayString == "⇧⌘V")
            #expect(prefs.nextListShortcut?.displayString == "⌘→")
            #expect(prefs.previousListShortcut?.displayString == "⌘←")
            #expect(prefs.panelHeight == Preferences.defaultPanelHeight)
            #expect(prefs.lastList == .history)
            #expect(!prefs.accessibilityPromptSuppressed)
        }
    }

    @Test func valuesPersist() throws {
        try withDefaults { defaults in
            let board = UUID()
            do {
                let prefs = Preferences(defaults: defaults)
                prefs.retention = .year
                prefs.pasteMode = .clipboard
                prefs.alwaysPlainText = true
                prefs.soundEffects = true
                prefs.showDuringScreenSharing = true
                prefs.panelHeight = 420
                prefs.lastList = .pinboard(board)
                prefs.accessibilityPromptSuppressed = true
                prefs.openPanelShortcut = KeyboardShortcut(keyCode: UInt16(kVK_ANSI_B), modifiers: [.command, .option])
                prefs.nextListShortcut = nil
            }
            let reloaded = Preferences(defaults: defaults)
            #expect(reloaded.retention == .year)
            #expect(reloaded.pasteMode == .clipboard)
            #expect(reloaded.alwaysPlainText)
            #expect(reloaded.soundEffects)
            #expect(reloaded.showDuringScreenSharing)
            #expect(reloaded.panelHeight == 420)
            #expect(reloaded.lastList == .pinboard(board))
            #expect(reloaded.accessibilityPromptSuppressed)
            #expect(reloaded.openPanelShortcut?.displayString == "⌥⌘B")
            #expect(reloaded.nextListShortcut == nil, "a cleared shortcut stays cleared")
            #expect(reloaded.action(using: .previousListDefault) == .previousList)

            reloaded.resetShortcutsToDefaults()
            #expect(Preferences(defaults: defaults).openPanelShortcut == .openPanelDefault)
            #expect(Preferences(defaults: defaults).nextListShortcut == .nextListDefault)
        }
    }

    @Test func shortcutModifiers() {
        let shortcut = KeyboardShortcut.openPanelDefault
        #expect(shortcut.keyCode == UInt16(kVK_ANSI_V))
        #expect(shortcut.carbonModifiers == UInt32(cmdKey | shiftKey))
        let withNoise = KeyboardShortcut(keyCode: 1, modifiers: [.command, .capsLock, .function])
        #expect(withNoise.modifierFlags == [.command])
    }

    /// F13–F20 showed as "#105" and similar.
    @Test func keyNamesForAllFunctionKeys() {
        let names = KeyboardShortcut.functionKeyCodes.map { KeyboardShortcut(keyCode: UInt16($0), modifiers: []).displayString }
        #expect(names == (1...20).map { "F\($0)" })
        #expect(KeyboardShortcut(keyCode: UInt16(kVK_F13), modifiers: [.shift]).displayString == "⇧F13")
        #expect(KeyboardShortcut(keyCode: UInt16(kVK_ANSI_KeypadEnter), modifiers: [.command]).displayString == "⌘⌤")
        // A key without a name never shows a bare code like "#105".
        #expect(KeyboardShortcut(keyCode: 0x7F, modifiers: [.command]).displayString == "⌘Taste 127")
    }

    @Test func pauseController() throws {
        try withDefaults { defaults in
            let calendar = Calendar(identifier: .gregorian)
            let base = calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 14, minute: 15))!
            let pause = PauseController(defaults: defaults)
            pause.now = { base }
            #expect(!pause.isPaused)
            #expect(pause.statusText(calendar: calendar) == nil)

            pause.pause(for: .fifteenMinutes)
            #expect(pause.isPaused)
            #expect(pause.statusText(calendar: calendar) == "Pausiert bis 14:30")

            pause.pause(for: .untilTomorrow)
            #expect(pause.statusText(calendar: calendar) == "Pausiert bis morgen, 00:00")

            pause.pause(for: .untilResumed)
            #expect(pause.pausedUntil == .distantFuture)
            #expect(pause.statusText(calendar: calendar) == "Pausiert")
            #expect(PauseController(defaults: defaults).isPaused, "pause survives a relaunch")

            pause.resume()
            #expect(!pause.isPaused)
            #expect(!PauseController(defaults: defaults).isPaused)
        }
    }

    @Test func pauseDurations() {
        let calendar = Calendar(identifier: .gregorian)
        let base = calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 23, minute: 0))!
        #expect(PauseDuration.fifteenMinutes.endDate(from: base).timeIntervalSince(base) == 900)
        #expect(PauseDuration.oneHour.endDate(from: base).timeIntervalSince(base) == 3_600)
        #expect(PauseDuration.eightHours.endDate(from: base).timeIntervalSince(base) == 28_800)
        #expect(PauseDuration.untilTomorrow.endDate(from: base, calendar: calendar)
            == calendar.date(from: DateComponents(year: 2026, month: 12, day: 7)))
        #expect(PauseDuration.allCases.map(\.displayName) == ["15 Minuten", "1 Stunde", "8 Stunden", "Bis morgen", "Bis zur Fortsetzung"])
    }

    @Test func retentionPeriods() {
        let calendar = Calendar(identifier: .gregorian)
        let base = calendar.date(from: DateComponents(year: 2026, month: 3, day: 31, hour: 12))!
        #expect(RetentionPeriod.forever.cutoff(from: base) == nil)
        #expect(RetentionPeriod.day.cutoff(from: base, calendar: calendar) == calendar.date(byAdding: .day, value: -1, to: base))
        #expect(RetentionPeriod.month.cutoff(from: base, calendar: calendar) == calendar.date(from: DateComponents(year: 2026, month: 2, day: 28, hour: 12)))
        #expect(RetentionPeriod.year.isLonger(than: .month))
        #expect(!RetentionPeriod.day.isLonger(than: .week))
        #expect(RetentionPeriod.allCases.map(\.displayName) == ["1 Tag", "1 Woche", "1 Monat", "1 Jahr", "Unbegrenzt"])
    }

    @Test func environmentSwitches() {
        let env = AblageEnvironment(variables: [
            "ABLAGE_DATA_DIR": "/tmp/ablage-daten",
            "ABLAGE_PASTEBOARD": "local.ablage.e2e",
            "ABLAGE_DISABLE_HOTKEY": "1",
            "ABLAGE_DOCK_ICON": "1",
        ])
        #expect(env.showsDockIcon)
        #expect(env.activationPolicy == .regular)
        #expect(env.dataDirectory?.path == "/tmp/ablage-daten")
        #expect(env.pasteboardName == "local.ablage.e2e")
        #expect(env.hotKeysDisabled)
        #expect(DataLocation.resolve(environment: env).databaseURL.path == "/tmp/ablage-daten/ablage.sqlite")
        #expect(env.pasteboard().name.rawValue == "local.ablage.e2e")

        let none = AblageEnvironment(variables: [:])
        #expect(none.dataDirectory == nil)
        #expect(!none.hotKeysDisabled)
        #expect(!none.showsDockIcon)
        #expect(none.activationPolicy == .accessory)
        #expect(DataLocation.resolve(environment: none).root.path.hasSuffix("Library/Application Support/Ablage"))
        #expect(none.pasteboard() == NSPasteboard.general)
    }

    @Test func itemListStorageValues() {
        let id = UUID()
        #expect(ItemList(storageValue: ItemList.history.storageValue) == .history)
        #expect(ItemList(storageValue: ItemList.pinboard(id).storageValue) == .pinboard(id))
        #expect(ItemList(storageValue: "unsinn") == nil)
    }

    @Test func pinboardColourMatching() {
        #expect(PinboardColor.closest(toHex: "#FF0000") == .red)
        #expect(PinboardColor.closest(toHex: "#0A84FF") == .blue)
        #expect(PinboardColor.closest(toHex: "#34C759") == .green)
        #expect(PinboardColor.suggested(forIndex: PinboardColor.allCases.count) == PinboardColor.allCases[0])
    }

    @Test func importerRejectsMissingStore() async throws {
        let (store, _dir) = try makeStore()
        await #expect(throws: PasteImportError.storeNotFound("/nonexistent")) {
            try await PasteImporter().importStore(at: URL(fileURLWithPath: "/nonexistent"), into: store, dryRun: true)
        }
        _ = _dir
    }
}

@Suite("Bilder")
struct ImageTests {
    @Test func thumbnailKeepsAspectRatio() throws {
        let png = makePNG(width: 300, height: 1200)
        let thumb = try #require(ImageProcessing.thumbnail(of: png, type: PasteboardTypes.png))
        #expect(thumb.originalSize == PixelSize(width: 300, height: 1200))
        #expect(ImageProcessing.pixelSize(of: thumb.png, type: PasteboardTypes.png) == PixelSize(width: 128, height: 512))
    }

    @Test func iconColour() throws {
        let red = makeCGImage(width: 64, height: 64, red: 0.9, green: 0.1, blue: 0.1)
        let hex = try #require(IconColor.dominantColorHex(of: red))
        let rgb = try #require(RGB(hex: hex))
        #expect(rgb.red > 0.8 && rgb.green < 0.2 && rgb.blue < 0.2)
        let grey = makeCGImage(width: 64, height: 64, red: 0.5, green: 0.5, blue: 0.5)
        #expect(IconColor.dominantColorHex(of: grey) == nil)
    }
}
