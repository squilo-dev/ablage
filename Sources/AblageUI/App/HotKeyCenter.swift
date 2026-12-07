import AblageCore
import AppKit
import Carbon.HIToolbox
import Observation
import os

/// Why a global shortcut may not work.
public enum HotKeyProblem: Equatable, Sendable {
    /// `RegisterEventHotKey` failed. It only fails for conflicts inside this process or invalid keys.
    case notRegistered(OSStatus)
    /// macOS uses the combination itself (an enabled shortcut under Systemeinstellungen > Tastatur >
    /// Tastaturkurzbefehle, or a reserved one such as ⌘⇥). Registration succeeds, but macOS gets the keys first.
    case usedBySystem
}

/// Global hot keys through Carbon `RegisterEventHotKey` (SPEC §5): only "Ablage öffnen" is global; the list
/// shortcuts (⌘←/⌘→) work inside the panel. Re-registers when the preferences change and reports the problems
/// it can detect instead of failing silently.
///
/// Not detectable: another app holding the same combination (Paste with ⇧⌘V, for example).
/// `RegisterEventHotKey` succeeds in both processes and macOS offers no way to list other apps' hot keys.
/// `KnownHotKeyApps` only tells whether such an app is running.
@MainActor
@Observable
public final class HotKeyCenter {
    /// Actions registered globally.
    public static let globalActions: [ShortcutAction] = [.openPanel]

    /// Detected problems per action. Empty when everything works as far as Ablage can tell.
    public internal(set) var problems: [ShortcutAction: HotKeyProblem] = [:]
    /// Shortcuts currently registered.
    public private(set) var registered: [ShortcutAction: KeyboardShortcut] = [:]
    /// True with `ABLAGE_DISABLE_HOTKEY=1`.
    public let isDisabled: Bool
    /// True while suspended (the settings window suspends while recording a shortcut).
    public private(set) var isSuspended = false

    @ObservationIgnored public var onTrigger: ((ShortcutAction) -> Void)?
    /// Enabled system-wide shortcuts, read at each registration (replaceable for tests).
    @ObservationIgnored var systemShortcuts: () -> Set<KeyboardShortcut> = { SystemShortcuts.symbolicHotKeys() }
    @ObservationIgnored private var refs: [ShortcutAction: EventHotKeyRef] = [:]
    @ObservationIgnored private var handlerRef: EventHandlerRef?
    @ObservationIgnored private var lastShortcuts: [ShortcutAction: KeyboardShortcut?] = [:]
    @ObservationIgnored private let log = Logger(subsystem: "local.ablage", category: "hotkeys")

    /// Four-char signature "ABLG".
    static let signature: OSType = 0x41424C47

    public init(disabled: Bool) {
        isDisabled = disabled
    }

    /// Registers the shortcuts from the preferences (call again after changes).
    public func update(from preferences: Preferences) {
        var wanted: [ShortcutAction: KeyboardShortcut?] = [:]
        for action in Self.globalActions { wanted[action] = preferences.shortcut(for: action) }
        lastShortcuts = wanted
        guard !isDisabled, !isSuspended else { return }
        installHandlerIfNeeded()
        unregisterAll()
        for action in Self.globalActions {
            guard let shortcut = wanted[action] ?? nil else { continue }
            register(shortcut, for: action)
        }
    }

    /// Temporarily removes all hot keys (shortcut recorder). Detected problems stay: they belong to the configured
    /// shortcuts, and the settings keep showing them while another field records.
    public func suspend() {
        isSuspended = true
        unregisterAll(keepingProblems: true)
    }

    public func resume() {
        isSuspended = false
        guard !isDisabled else { return }
        installHandlerIfNeeded()
        for action in Self.globalActions {
            if let shortcut = lastShortcuts[action] ?? nil { register(shortcut, for: action) }
        }
    }

    /// German message for a detected problem, e.g. for the settings window and the status menu.
    public func failureMessage(for action: ShortcutAction) -> String? {
        guard let problem = problems[action], let shortcut = lastShortcuts[action] ?? nil else { return nil }
        return Self.message(for: problem, keys: KeyboardLayout.current.displayString(for: shortcut))
    }

    static func message(for problem: HotKeyProblem, keys: String) -> String {
        switch problem {
        case .notRegistered: "\(keys) lässt sich nicht als globales Kürzel einrichten."
        case .usedBySystem: "macOS nutzt \(keys) schon systemweit, das Kürzel greift eventuell nicht."
        }
    }

    /// Problem of one registration: the Carbon status, then the system's own shortcuts.
    static func problem(status: OSStatus, shortcut: KeyboardShortcut, systemShortcuts: Set<KeyboardShortcut>) -> HotKeyProblem? {
        if status != noErr { return .notRegistered(status) }
        if systemShortcuts.contains(shortcut) || SystemShortcuts.reserved[shortcut] != nil { return .usedBySystem }
        return nil
    }

    // MARK: Carbon

    private func register(_ shortcut: KeyboardShortcut, for action: ShortcutAction) {
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: Self.identifier(for: action))
        let status = RegisterEventHotKey(
            UInt32(shortcut.keyCode), shortcut.carbonModifiers, id, GetApplicationEventTarget(), 0, &ref
        )
        var result = status
        if status == noErr, let ref {
            refs[action] = ref
            registered[action] = shortcut
        } else {
            if result == noErr { result = OSStatus(eventInternalErr) }
            log.error("Hot key \(shortcut.displayString, privacy: .public) not registered: \(result)")
        }
        problems[action] = Self.problem(status: result, shortcut: shortcut, systemShortcuts: systemShortcuts())
    }

    private func unregisterAll(keepingProblems: Bool = false) {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        refs.removeAll()
        registered.removeAll()
        if !keepingProblems { problems.removeAll() }
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == HotKeyCenter.signature else { return OSStatus(eventNotHandledErr) }
            let center = Unmanaged<HotKeyCenter>.fromOpaque(context).takeUnretainedValue()
            let rawID = hotKeyID.id
            MainActor.assumeIsolated {
                if let action = HotKeyCenter.action(for: rawID) { center.onTrigger?(action) }
            }
            return noErr
        }, 1, &spec, context, &handlerRef)
    }

    nonisolated static func identifier(for action: ShortcutAction) -> UInt32 {
        UInt32(ShortcutAction.allCases.firstIndex(of: action) ?? 0) + 1
    }

    nonisolated static func action(for identifier: UInt32) -> ShortcutAction? {
        let index = Int(identifier) - 1
        return ShortcutAction.allCases.indices.contains(index) ? ShortcutAction.allCases[index] : nil
    }
}

/// Running apps that open with the same kind of global shortcut. Their hot keys cannot be read, only whether they
/// run (`NSWorkspace.runningApplications`; nothing of their data is touched).
@MainActor
enum KnownHotKeyApps {
    /// Bundle id prefix and name. Paste opens with ⇧⌘V by default, like Ablage.
    static let apps: [(bundlePrefix: String, name: String)] = [("com.wiheads.paste", "Paste")]

    /// Name of the first known app that is running, nil when none is.
    static func running(bundleIDs: [String]) -> String? {
        for id in bundleIDs {
            if let app = apps.first(where: { id.hasPrefix($0.bundlePrefix) }) { return app.name }
        }
        return nil
    }

    static func running() -> String? {
        running(bundleIDs: NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }
}
