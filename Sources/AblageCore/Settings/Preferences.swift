import Foundation
import Observation

/// Configurable shortcuts (Settings → Tastenkürzel).
public enum ShortcutAction: String, Sendable, Hashable, CaseIterable {
    case openPanel
    case nextList
    case previousList

    public var displayName: String {
        switch self {
        case .openPanel: "Ablage öffnen"
        case .nextList: "Nächstes Pinboard"
        case .previousList: "Vorheriges Pinboard"
        }
    }

    public var defaultShortcut: KeyboardShortcut {
        switch self {
        case .openPanel: .openPanelDefault
        case .nextList: .nextListDefault
        case .previousList: .previousListDefault
        }
    }
}

/// All user settings (SPEC §8), observable and persisted in `UserDefaults`.
///
/// Every property writes through to `defaults` on change. Pass a suite (`UserDefaults(suiteName:)`) in tests.
/// Pause state lives in `PauseController` (same defaults).
@MainActor
@Observable
public final class Preferences {
    @ObservationIgnored public let defaults: UserDefaults

    public static let defaultPanelHeight: Double = 300
    public static let minimumPanelHeight: Double = 120

    // Allgemein
    /// "Verlauf behalten". Default 1 Monat.
    public var retention: RetentionPeriod { didSet { defaults.set(retention.rawValue, forKey: Key.retention) } }
    /// "Einfügen": In aktive App (default) / In die Zwischenablage.
    public var pasteMode: PasteMode { didSet { defaults.set(pasteMode.rawValue, forKey: Key.pasteMode) } }
    /// "Immer als reinen Text einfügen". Default off.
    public var alwaysPlainText: Bool { didSet { defaults.set(alwaysPlainText, forKey: Key.alwaysPlainText) } }
    /// "Beim Anmelden öffnen". Only the flag; the app shell registers `SMAppService.mainApp`.
    public var launchAtLogin: Bool { didSet { defaults.set(launchAtLogin, forKey: Key.launchAtLogin) } }
    /// "In der Menüleiste anzeigen". Default on.
    public var showInMenuBar: Bool { didSet { defaults.set(showInMenuBar, forKey: Key.showInMenuBar) } }
    /// "Toneffekte" (system sounds on copy/paste). Default off.
    public var soundEffects: Bool { didSet { defaults.set(soundEffects, forKey: Key.soundEffects) } }

    // Datenschutz
    /// "Linkvorschauen laden". Default on.
    public var linkPreviews: Bool { didSet { defaults.set(linkPreviews, forKey: Key.linkPreviews) } }
    /// "Bei Bildschirmfreigabe anzeigen". Default off (panel hidden from screen sharing).
    public var showDuringScreenSharing: Bool {
        didSet { defaults.set(showDuringScreenSharing, forKey: Key.showDuringScreenSharing) }
    }

    // Tastenkürzel (nil = cleared)
    public var openPanelShortcut: KeyboardShortcut? {
        didSet { storeShortcut(openPanelShortcut, for: .openPanel) }
    }
    public var nextListShortcut: KeyboardShortcut? {
        didSet { storeShortcut(nextListShortcut, for: .nextList) }
    }
    public var previousListShortcut: KeyboardShortcut? {
        didSet { storeShortcut(previousListShortcut, for: .previousList) }
    }

    // Panel state
    /// Panel height in points (dragging the top edge).
    public var panelHeight: Double { didSet { defaults.set(panelHeight, forKey: Key.panelHeight) } }
    /// The list shown when the panel was last open.
    public var lastList: ItemList { didSet { defaults.set(lastList.storageValue, forKey: Key.lastList) } }

    // Prompts
    /// "Nicht mehr fragen" in the direct-paste Accessibility prompt.
    public var accessibilityPromptSuppressed: Bool {
        didSet { defaults.set(accessibilityPromptSuppressed, forKey: Key.accessibilityPromptSuppressed) }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        retention = defaults.string(forKey: Key.retention).flatMap(RetentionPeriod.init(rawValue:)) ?? .default
        pasteMode = defaults.string(forKey: Key.pasteMode).flatMap(PasteMode.init(rawValue:)) ?? .activeApp
        alwaysPlainText = defaults.object(forKey: Key.alwaysPlainText) as? Bool ?? false
        launchAtLogin = defaults.object(forKey: Key.launchAtLogin) as? Bool ?? false
        showInMenuBar = defaults.object(forKey: Key.showInMenuBar) as? Bool ?? true
        soundEffects = defaults.object(forKey: Key.soundEffects) as? Bool ?? false
        linkPreviews = defaults.object(forKey: Key.linkPreviews) as? Bool ?? true
        showDuringScreenSharing = defaults.object(forKey: Key.showDuringScreenSharing) as? Bool ?? false
        openPanelShortcut = Self.loadShortcut(.openPanel, from: defaults)
        nextListShortcut = Self.loadShortcut(.nextList, from: defaults)
        previousListShortcut = Self.loadShortcut(.previousList, from: defaults)
        let height = defaults.object(forKey: Key.panelHeight) as? Double ?? Self.defaultPanelHeight
        panelHeight = max(height, Self.minimumPanelHeight)
        lastList = defaults.string(forKey: Key.lastList).flatMap(ItemList.init(storageValue:)) ?? .history
        accessibilityPromptSuppressed = defaults.object(forKey: Key.accessibilityPromptSuppressed) as? Bool ?? false
    }

    // MARK: Shortcuts

    public func shortcut(for action: ShortcutAction) -> KeyboardShortcut? {
        switch action {
        case .openPanel: openPanelShortcut
        case .nextList: nextListShortcut
        case .previousList: previousListShortcut
        }
    }

    public func setShortcut(_ shortcut: KeyboardShortcut?, for action: ShortcutAction) {
        switch action {
        case .openPanel: openPanelShortcut = shortcut
        case .nextList: nextListShortcut = shortcut
        case .previousList: previousListShortcut = shortcut
        }
    }

    /// "Auf Standard zurücksetzen".
    public func resetShortcutsToDefaults() {
        for action in ShortcutAction.allCases { setShortcut(action.defaultShortcut, for: action) }
    }

    /// Another action that already uses `shortcut`, for conflict detection.
    public func action(using shortcut: KeyboardShortcut, except action: ShortcutAction? = nil) -> ShortcutAction? {
        ShortcutAction.allCases.first { $0 != action && self.shortcut(for: $0) == shortcut }
    }

    private func storeShortcut(_ shortcut: KeyboardShortcut?, for action: ShortcutAction) {
        let key = Key.shortcut(action)
        if let shortcut, let data = try? JSONEncoder().encode(shortcut) {
            defaults.set(data, forKey: key)
        } else {
            defaults.set(Data(), forKey: key) // explicitly cleared
        }
    }

    private static func loadShortcut(_ action: ShortcutAction, from defaults: UserDefaults) -> KeyboardShortcut? {
        guard let data = defaults.data(forKey: Key.shortcut(action)) else { return action.defaultShortcut }
        if data.isEmpty { return nil }
        return (try? JSONDecoder().decode(KeyboardShortcut.self, from: data)) ?? action.defaultShortcut
    }

    // MARK: Keys

    enum Key {
        static let retention = "retention"
        static let pasteMode = "pasteMode"
        static let alwaysPlainText = "alwaysPlainText"
        static let launchAtLogin = "launchAtLogin"
        static let showInMenuBar = "showInMenuBar"
        static let soundEffects = "soundEffects"
        static let linkPreviews = "linkPreviews"
        static let showDuringScreenSharing = "showDuringScreenSharing"
        static let panelHeight = "panelHeight"
        static let lastList = "lastList"
        static let accessibilityPromptSuppressed = "accessibilityPromptSuppressed"
        static let pausedUntil = "pausedUntil"
        static func shortcut(_ action: ShortcutAction) -> String { "shortcut.\(action.rawValue)" }
    }
}
