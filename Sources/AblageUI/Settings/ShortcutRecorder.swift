import AblageCore
import AppKit
import Carbon.HIToolbox
import Observation

/// Records one shortcut at a time with a local event monitor, so ⌘-combinations reach the recorder before the
/// main menu. ⎋ cancels, ⌫ clears ("Keine"), a click anywhere ends the recording.
@MainActor
@Observable
final class ShortcutRecorder {
    enum Result: Equatable {
        case shortcut(KeyboardShortcut)
        case cleared
        case cancelled
    }

    /// The action being recorded, nil when idle.
    private(set) var action: ShortcutAction?
    /// Modifiers held right now (shown while recording).
    var heldModifiers: NSEvent.ModifierFlags = []

    @ObservationIgnored var onFinish: (ShortcutAction, Result) -> Void = { _, _ in }
    @ObservationIgnored var onStart: () -> Void = {}
    @ObservationIgnored var onStop: () -> Void = {}
    /// False in tests: no event monitor is installed, events go through `handle(_:)` directly.
    @ObservationIgnored var installsMonitor = true
    @ObservationIgnored private var monitor: Any?
    /// A click while recording ends the recording on mouse down, before the clicked button acts on mouse up.
    /// The buttons of the field that was recording (the field itself and its x) must then do nothing more.
    @ObservationIgnored private var clickCancel: (action: ShortcutAction, at: Date)?

    var isRecording: Bool { action != nil }

    /// Click on a recorder field: starts recording, or ends it when this field was just recording.
    func toggle(_ action: ShortcutAction) {
        if consumeClickCancel(for: action) { return }
        if self.action == action {
            finish(.cancelled)
        } else {
            start(action)
        }
    }

    /// True when the click that is ending right now already cancelled the recording of `action` on mouse down.
    /// Clears the marker: only the button action of that same click may use it.
    func consumeClickCancel(for action: ShortcutAction) -> Bool {
        defer { clickCancel = nil }
        guard let cancel = clickCancel else { return false }
        return cancel.action == action && Date().timeIntervalSince(cancel.at) < 1
    }

    func start(_ action: ShortcutAction) {
        if self.action != nil { finish(.cancelled) }
        self.action = action
        heldModifiers = []
        onStart()
        guard installsMonitor else { return }
        heldModifiers = NSEvent.modifierFlags.intersection(KeyboardShortcut.relevantModifiers)
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            let swallow = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return swallow ? nil : event
        }
    }

    /// Ends a recording without a result (window closed, other tab).
    func cancel() {
        guard action != nil else { return }
        finish(.cancelled)
    }

    /// Processes one event while recording. Returns true when the event is consumed.
    func handle(_ event: NSEvent) -> Bool {
        guard action != nil else { return false }
        let modifiers = event.modifierFlags.intersection(KeyboardShortcut.relevantModifiers)
        switch event.type {
        case .flagsChanged:
            heldModifiers = modifiers
            return true
        case .keyDown:
            if event.isARepeat { return true }
            let key = Int(event.keyCode)
            if modifiers.isEmpty, key == kVK_Escape {
                finish(.cancelled)
            } else if modifiers.isEmpty, key == kVK_Delete || key == kVK_ForwardDelete {
                finish(.cleared)
            } else {
                finish(.shortcut(KeyboardShortcut(keyCode: event.keyCode, modifiers: modifiers)))
            }
            return true
        case .leftMouseDown, .rightMouseDown:
            if let action { clickCancel = (action, Date()) }
            finish(.cancelled)
            return false
        default:
            return false
        }
    }

    private func finish(_ result: Result) {
        guard let action else { return }
        self.action = nil
        heldModifiers = []
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        onStop()
        onFinish(action, result)
    }
}
