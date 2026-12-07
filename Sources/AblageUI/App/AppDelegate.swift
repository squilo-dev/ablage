import AblageCore
import AppKit
import os

/// Application delegate of the menu bar app.
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public private(set) var app: AblageApp?
    private var pendingURLs: [URL] = []
    private let log = Logger(subsystem: "local.ablage", category: "app")

    public override init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(AblageEnvironment.current.activationPolicy)
        do {
            let context = try AppContext.live()
            let app = AblageApp(context: context)
            self.app = app
            app.start()
            for url in pendingURLs { app.handle(url) }
            pendingURLs.removeAll()
        } catch {
            log.fault("Start fehlgeschlagen: \(String(describing: error), privacy: .public)")
            let alert = NSAlert()
            alert.messageText = "Ablage kann nicht starten."
            alert.informativeText = "Die Datenbank lässt sich nicht öffnen: \(error)"
            alert.addButton(withTitle: "Beenden")
            alert.disableHyphenation()
            NSApp.activate()
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        guard let app else {
            pendingURLs.append(contentsOf: urls)
            return
        }
        for url in urls { app.handle(url) }
    }

    /// Opening Ablage again (Finder, Spotlight) shows the settings: the only way back when the menu bar icon is off.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        app?.openSettings(.general)
        return false
    }

    /// ⌘Q (the main menu's key equivalents also fire while Ablage is inactive), "Ablage beenden", logging out:
    /// an editor with unsaved changes asks "Änderungen sichern?" first.
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        app?.panelModel.edit.terminationReply { quit in
            NSApp.reply(toApplicationShouldTerminate: quit)
        } ?? .terminateNow
    }

    public func applicationWillTerminate(_ notification: Notification) {
        app?.stop()
    }

    public func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Starts the menu bar app (never returns).
    public static func runApp() -> Never {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(AblageEnvironment.current.activationPolicy)
        withExtendedLifetime(delegate) {
            application.run()
        }
        exit(0)
    }
}
