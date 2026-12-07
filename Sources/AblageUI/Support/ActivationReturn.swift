import AppKit

/// Ablage activates only for its windows with a title bar (Einstellungen, Über Ablage). The panel, the editors and
/// the preview work without activating it. When the last of these windows closes while Ablage is still the active
/// app, the app that was active before gets the keyboard back: typing goes there again, and the next ⇧⌘V pastes
/// into it instead of into Ablage.
@MainActor
final class ActivationReturn {
    /// What to do after a window closed.
    enum Decision: Equatable {
        /// Nothing: Ablage is not active (the user already went elsewhere) or another such window is still open.
        case stay
        /// Hand activation to this app.
        case activate(NSRunningApplication)
        /// No app to return to: hide Ablage, so macOS activates the next app.
        case hide
    }

    /// The app that was active before Ablage (the last other app that became active).
    private(set) var previousApp: NSRunningApplication?
    private var observer: NSObjectProtocol?
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    init() {
        remember(NSWorkspace.shared.frontmostApplication)
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.remember(app) }
        }
    }

    /// Notes an app that became active; Ablage itself is ignored.
    func remember(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ownPID else { return }
        previousApp = app
    }

    /// Pure decision, unit-tested. `windowsVisible`: one of Ablage's non-activating windows (panel, editor, preview)
    /// is still on screen; hiding the app would take it away, so Ablage then stays active instead.
    static func decide(isActive: Bool, titledWindowOpen: Bool, previous: NSRunningApplication?,
                       windowsVisible: Bool) -> Decision {
        guard isActive, !titledWindowOpen else { return .stay }
        if let previous, !previous.isTerminated { return .activate(previous) }
        return windowsVisible ? .stay : .hide
    }

    /// Call when a window with a title bar closed. Runs after the close finished, so `titledWindowOpen` sees the
    /// state without the closed window.
    func windowDidClose(titledWindowOpen: @escaping @MainActor () -> Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let decision = Self.decide(
                isActive: NSApp.isActive, titledWindowOpen: titledWindowOpen(), previous: previousApp,
                windowsVisible: NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.nonactivatingPanel) }
            )
            perform(decision)
        }
    }

    private func perform(_ decision: Decision) {
        switch decision {
        case .stay:
            break
        case .activate(let app):
            // Cooperative activation (macOS 14+): the active app yields, then the other app is activated from it.
            NSApp.yieldActivation(to: app)
            app.activate(from: .current, options: [])
        case .hide:
            NSApp.hide(nil)
        }
    }
}
