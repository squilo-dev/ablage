import AblageCore
import AppKit
import Observation

/// Confirmation dialogs of the settings window.
public enum SettingsConfirmation: Equatable, Sendable {
    /// Lowering "Verlauf behalten" while older items exist.
    case reduceRetention(RetentionPeriod, affected: Int)
    /// "Verlauf löschen …"
    case eraseHistory
    /// "Auf Standard zurücksetzen …" in Tastenkürzel.
    case resetShortcuts

    public var title: String {
        switch self {
        case .reduceRetention(let period, _): "Einträge älter als \(period.displayName) löschen?"
        case .eraseHistory: "Verlauf wirklich löschen?"
        case .resetShortcuts: "Alle Tastenkürzel auf Standard zurücksetzen?"
        }
    }

    @MainActor public var message: String {
        let keep = "Angeheftete Einträge und Pinboards bleiben erhalten. Das kann nicht rückgängig gemacht werden."
        switch self {
        case .reduceRetention(_, let affected):
            let count = affected == 1 ? "1 Eintrag im Verlauf ist" : "\(GermanFormat.number(affected)) Einträge im Verlauf sind"
            return "\(count) älter. \(keep)"
        case .eraseHistory:
            return keep
        case .resetShortcuts:
            return ShortcutAction.allCases
                .map { "\($0.displayName): \(KeyboardLayout.current.displayString(for: $0.defaultShortcut))" }
                .joined(separator: ", ") + "."
        }
    }

    public var confirmTitle: String {
        switch self {
        case .reduceRetention: "Löschen"
        case .eraseHistory: "Verlauf löschen"
        case .resetShortcuts: "Zurücksetzen"
        }
    }

    public var isDestructive: Bool { self != .resetShortcuts }
}

/// "Aus Paste importieren …" progress.
public enum ImportState: Equatable, Sendable {
    case idle
    case running
    case finished(PasteImportReport)
    case failed(String)
}

/// Message under a shortcut row after recording.
public enum ShortcutNotice: Equatable, Sendable {
    case error(String)
    case warning(String)
    case info(String)
}

/// State and actions of the settings window. Everything is bound live to `Preferences`; system access
/// (login item, Accessibility, dialogs, open panel) goes through replaceable closures for tests and snapshots.
@MainActor
@Observable
public final class SettingsModel {
    public let context: AppContext
    @ObservationIgnored public let hotKeys: HotKeyCenter?

    public var tab: SettingsTab = .general {
        didSet { if oldValue != tab { recorder.cancel() } }
    }

    public private(set) var loginItemStatus: LoginItemStatus = .unavailable
    public private(set) var loginItemError: String?
    public private(set) var accessibilityTrusted = false
    public private(set) var pasteboardAccess: PasteboardAccessState = .allowed
    public private(set) var stats: StoreStats?
    public internal(set) var importState: ImportState = .idle
    public private(set) var shortcutNotices: [ShortcutAction: ShortcutNotice] = [:]
    /// Error of the last action (Verlauf löschen, Verlauf behalten).
    public private(set) var actionError: String?
    /// Changes when a retention change is cancelled, so the picker shows the kept value again.
    public private(set) var retentionPickerRevision = 0
    /// Running app that may hold the same global shortcut (Paste), nil when none runs. See `KnownHotKeyApps`.
    public private(set) var runningHotKeyApp: String?
    let recorder = ShortcutRecorder()

    // Replaceable for tests and snapshots.
    @ObservationIgnored var loginItem: any LoginItemControlling
    @ObservationIgnored var importer: any PasteImporting = PasteImporter()
    @ObservationIgnored var confirm: (SettingsConfirmation) async -> Bool = { _ in false }
    @ObservationIgnored var chooseImportFile: () async -> URL? = { nil }
    @ObservationIgnored var accessibilityCheck: () -> Bool = { DirectPaste.isTrusted }
    @ObservationIgnored var makeValidator: () -> ShortcutValidator = { ShortcutValidator.live() }
    @ObservationIgnored var layout = KeyboardLayout.current
    @ObservationIgnored var now: () -> Date = { Date() }
    @ObservationIgnored var findRunningHotKeyApp: () -> String? = { KnownHotKeyApps.running() }

    public init(context: AppContext, hotKeys: HotKeyCenter?, loginItem: (any LoginItemControlling)? = nil) {
        self.context = context
        self.hotKeys = hotKeys
        self.loginItem = loginItem ?? (context.isSnapshot ? FakeLoginItem() : SystemLoginItem())
        if context.isSnapshot {
            accessibilityCheck = { false }
            makeValidator = { ShortcutValidator(menuEntries: [], systemShortcuts: [], layout: .current) }
            findRunningHotKeyApp = { nil }
        }
        recorder.onStart = { [weak self] in self?.hotKeys?.suspend() }
        recorder.onStop = { [weak self] in self?.hotKeys?.resume() }
        recorder.onFinish = { [weak self] action, result in self?.finishRecording(action, result) }
        refreshStatus()
    }

    private var preferences: Preferences { context.preferences }
    private var store: ItemStore { context.store }

    // MARK: Live status

    /// Login item, Accessibility, pasteboard access and apps that may hold the same shortcut. Called on show, on app
    /// activation and every few seconds while the window is open (none of them sends a reliable change notification).
    public func refreshStatus() {
        let status = loginItem.status
        if status != loginItemStatus { loginItemStatus = status }
        if status != .unavailable, preferences.launchAtLogin != status.isRegistered {
            preferences.launchAtLogin = status.isRegistered
        }
        let trusted = accessibilityCheck()
        if trusted != accessibilityTrusted { accessibilityTrusted = trusted }
        context.monitor?.refreshAccessState()
        let access = context.accessState
        if access != pasteboardAccess { pasteboardAccess = access }
        let other = findRunningHotKeyApp()
        if other != runningHotKeyApp { runningHotKeyApp = other }
    }

    // MARK: Allgemein

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try loginItem.setEnabled(enabled)
            loginItemError = nil
        } catch {
            loginItemError = enabled
                ? "Anmeldeobjekt nicht eingerichtet: \(Self.describe(error))"
                : "Anmeldeobjekt nicht entfernt: \(Self.describe(error))"
        }
        refreshStatus()
    }

    public func openLoginItemSettings() {
        guard !context.isSnapshot else { return }
        loginItem.openSystemSettings()
    }

    public func setSoundEffects(_ enabled: Bool) {
        preferences.soundEffects = enabled
        if enabled, !context.isSnapshot { context.sounds.play(.copy) }
    }

    /// "Verlauf behalten": a shorter period asks first when older items exist, then removes them right away.
    public func requestRetention(_ period: RetentionPeriod) async {
        let current = preferences.retention
        guard period != current else { return }
        actionError = nil
        guard current.isLonger(than: period), let cutoff = period.cutoff(from: now()) else {
            preferences.retention = period
            return
        }
        let affected = store.historyCount(olderThan: cutoff)
        if affected > 0 {
            guard await confirm(.reduceRetention(period, affected: affected)) else {
                retentionPickerRevision += 1
                return
            }
        }
        preferences.retention = period
        do {
            try store.purgeHistory(olderThan: cutoff)
        } catch {
            actionError = "Ältere Einträge nicht gelöscht: \(Self.describe(error))"
        }
        await store.collectGarbage()
    }

    /// "Verlauf löschen …" with confirmation.
    public func eraseHistory() async {
        actionError = nil
        guard await confirm(.eraseHistory) else { return }
        do {
            try store.eraseHistory()
        } catch {
            actionError = "Verlauf nicht gelöscht: \(Self.describe(error))"
        }
        await store.collectGarbage()
    }

    public func requestAccessibility() {
        guard !context.isSnapshot else { return }
        DirectPaste.requestTrust(prompt: true)
        refreshStatus()
    }

    public func openAccessibilitySettings() {
        guard !context.isSnapshot else { return }
        NSWorkspace.shared.open(DirectPaste.accessibilitySettingsURL)
    }

    // MARK: Tastenkürzel

    public func shortcutText(for action: ShortcutAction) -> String? {
        preferences.shortcut(for: action).map(layout.displayString(for:))
    }

    public func toggleRecording(_ action: ShortcutAction) {
        recorder.toggle(action)
    }

    public func clearShortcut(_ action: ShortcutAction) {
        recorder.cancel()
        finishRecording(action, .cleared)
    }

    /// The x button next to a recorder field: "Abbrechen" while that field records, else "Kürzel entfernen".
    /// A click while recording ends the recording on mouse down already; the button action on mouse up then
    /// must not remove the shortcut that was just kept.
    public func clearButtonClicked(_ action: ShortcutAction) {
        if recorder.consumeClickCancel(for: action) { return }
        if recorder.action == action {
            recorder.cancel()
        } else {
            clearShortcut(action)
        }
    }

    /// "Auf Standard zurücksetzen …" with confirmation.
    public func resetShortcuts() async {
        recorder.cancel()
        guard await confirm(.resetShortcuts) else { return }
        preferences.resetShortcutsToDefaults()
        shortcutNotices.removeAll()
    }

    /// What Ablage can tell about a global shortcut: a problem `HotKeyCenter` detected, else a running app that may
    /// use the same combination (Paste). Nil when nothing is known. Another app's hot keys cannot be read.
    public func registrationNotice(for action: ShortcutAction) -> ShortcutNotice? {
        guard HotKeyCenter.globalActions.contains(action), let shortcut = preferences.shortcut(for: action) else {
            return nil
        }
        if let hotKeys, let problem = hotKeys.problems[action], let message = hotKeys.failureMessage(for: action) {
            switch problem {
            case .notRegistered:
                return .error(message + " Die Ablage öffnet sich dann nur über das Menüleistensymbol.")
            case .usedBySystem:
                return .warning(message + " " + ShortcutValidator.systemSettingsHint)
            }
        }
        if let app = runningHotKeyApp, !hotKeysDisabled {
            let keys = layout.displayString(for: shortcut)
            return .warning(
                "\(app) läuft noch. Nutzt \(app) auch \(keys), öffnet das Kürzel eventuell \(app) statt der Ablage."
            )
        }
        return nil
    }

    /// Text of `registrationNotice(for:)`.
    public func registrationFailure(for action: ShortcutAction) -> String? {
        registrationNotice(for: action)?.text
    }

    /// The message under a shortcut row from the last recording, unless the registration line already says the
    /// same (a system shortcut is reported by both).
    func recordingNotice(for action: ShortcutAction) -> ShortcutNotice? {
        guard let notice = shortcutNotices[action], notice != registrationNotice(for: action) else { return nil }
        return notice
    }

    /// True when global shortcuts are switched off for this process (`ABLAGE_DISABLE_HOTKEY=1`).
    public var hotKeysDisabled: Bool { hotKeys?.isDisabled ?? false }

    func finishRecording(_ action: ShortcutAction, _ result: ShortcutRecorder.Result) {
        switch result {
        case .cancelled:
            return
        case .cleared:
            preferences.setShortcut(nil, for: action)
            shortcutNotices[action] = action == .openPanel
                ? .info("Ohne Kürzel öffnet sich die Ablage nur über das Menüleistensymbol.")
                : nil
        case .shortcut(let shortcut):
            if preferences.shortcut(for: action) == shortcut {
                shortcutNotices[action] = nil
                return
            }
            switch makeValidator().check(shortcut, for: action, current: preferences.shortcut(for:)) {
            case .ok:
                preferences.setShortcut(shortcut, for: action)
                shortcutNotices[action] = nil
            case .warning(let text):
                preferences.setShortcut(shortcut, for: action)
                shortcutNotices[action] = .warning(text)
            case .rejected(let text):
                shortcutNotices[action] = .error(text)
            }
        }
    }

    // MARK: Datenschutz

    public func openPasteboardSettings() {
        guard !context.isSnapshot else { return }
        NSWorkspace.shared.open(PasteboardAccess.privacySettingsURL)
    }

    // MARK: Daten

    public func loadStats() async {
        stats = await store.stats()
    }

    /// "Aus Paste importieren …": asks for the Paste database, then hands the chosen path to the Core importer.
    public func importFromPaste() async {
        guard importState != .running, let url = await chooseImportFile() else { return }
        await runImport(at: url)
    }

    func runImport(at url: URL) async {
        importState = .running
        do {
            let report = try await importer.importStore(at: url, into: store, dryRun: false)
            importState = .finished(report)
        } catch let error as PasteImportError {
            importState = .failed(error.description)
        } catch {
            importState = .failed("Import fehlgeschlagen: \(Self.describe(error))")
        }
        await loadStats()
    }

    public func revealDataFolder() {
        guard !context.isSnapshot else { return }
        NSWorkspace.shared.activateFileViewerSelecting([store.location.root])
    }

    /// Data folder with "~" for the home folder.
    public var dataFolderPath: String {
        (store.location.root.path as NSString).abbreviatingWithTildeInPath
    }

    /// Short text for an error: Swift errors by their description, Cocoa errors localized.
    static func describe(_ error: Error) -> String {
        type(of: error) is NSError.Type ? error.localizedDescription : String(describing: error)
    }
}
