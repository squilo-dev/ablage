import AblageCore
import AppKit

/// The core services shared by the panel, the feature controllers and the app shell.
///
/// Live: created by `AblageApp` from the process environment. Snapshots: created over a temporary fixture store
/// (no monitor, no pasteboard writes, own defaults suite).
@MainActor
public final class AppContext {
    public let environment: AblageEnvironment
    public let store: ItemStore
    public let preferences: Preferences
    public let pause: PauseController
    public let pasteService: PasteService
    /// Nil in snapshot mode.
    public let monitor: ClipboardMonitor?
    public let sounds: SoundEffects
    public let images: CardImageCache
    /// True while rendering snapshots: no side effects (no pasteboard, no system dialogs).
    public let isSnapshot: Bool
    /// Snapshot override for the pasteboard access hint.
    public var accessStateOverride: PasteboardAccessState?
    /// Clock for relative times (fixed in snapshots).
    public var now: () -> Date = { Date() }

    public init(
        environment: AblageEnvironment,
        store: ItemStore,
        defaults: UserDefaults,
        pasteboard: NSPasteboard,
        monitorEnabled: Bool,
        isSnapshot: Bool = false
    ) {
        self.environment = environment
        self.store = store
        self.isSnapshot = isSnapshot
        preferences = Preferences(defaults: defaults)
        pause = PauseController(defaults: defaults)
        pasteService = PasteService(store: store, pasteboard: pasteboard)
        monitor = monitorEnabled ? ClipboardMonitor(pasteboard: pasteboard, store: store, pauseController: pause) : nil
        sounds = SoundEffects(preferences: preferences)
        images = CardImageCache(store: store)
    }

    /// The live context: data dir and pasteboard from the environment.
    /// With `ABLAGE_DATA_DIR` the settings live in `<dir>/preferences.plist` instead of the `local.ablage` domain.
    public static func live(environment: AblageEnvironment = .current) throws -> AppContext {
        let store = try ItemStore(environment: environment)
        return AppContext(
            environment: environment,
            store: store,
            defaults: defaults(for: environment),
            pasteboard: environment.pasteboard(),
            monitorEnabled: true
        )
    }

    static func defaults(for environment: AblageEnvironment) -> UserDefaults {
        guard let dir = environment.dataDirectory else { return .standard }
        let path = dir.appendingPathComponent("preferences").path
        return UserDefaults(suiteName: path) ?? .standard
    }

    /// Current pasteboard access state (for the hint banner).
    public var accessState: PasteboardAccessState {
        accessStateOverride ?? monitor?.accessState ?? .allowed
    }
}
