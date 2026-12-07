import AblageCore
import AppKit
import Observation
import os

/// The running app: wires store, monitor, retention, feature controllers, panel, status item, hot keys, URL scheme.
@MainActor
public final class AblageApp: PanelHost {
    public let context: AppContext
    public let panelModel: PanelModel
    public let panelWindow: PanelWindowController
    public let hotKeys: HotKeyCenter
    public let settings: SettingsWindowController
    let retention: RetentionService
    let linkMetadata: LinkMetadataService
    let ocr: OCRService
    private var statusItem: StatusItemController?
    private let log = Logger(subsystem: "local.ablage", category: "app")

    public init(context: AppContext) {
        self.context = context
        panelModel = PanelModel(context: context)
        panelWindow = PanelWindowController(model: panelModel)
        hotKeys = HotKeyCenter(disabled: context.environment.hotKeysDisabled)
        settings = SettingsWindowController(context: context, hotKeys: hotKeys)
        retention = RetentionService(store: context.store, preferences: context.preferences)
        linkMetadata = LinkMetadataService(store: context.store, preferences: context.preferences)
        ocr = OCRService(store: context.store)
        panelModel.host = self
        panelModel.preview.linkMetadata = linkMetadata
    }

    public func start() {
        DragFiles.cleanUp()
        NSApp.mainMenu = MainMenu.make(app: self)

        panelModel.start()
        retention.start()
        linkMetadata.start()
        ocr.start()

        if let monitor = context.monitor {
            monitor.onCapture = { [weak self] result in
                guard let self else { return }
                self.panelModel.didCapture(result)
                self.statusItem?.animateCapture()
                self.context.sounds.play(.copy)
            }
            monitor.start()
        }

        statusItem = StatusItemController(
            context: context,
            hotKeys: hotKeys,
            actions: .init(
                togglePanel: { [weak self] in self?.panelWindow.toggle() },
                openPanel: { [weak self] in self?.panelWindow.show() },
                openSettings: { [weak self] in self?.openSettings(.general) },
                showAbout: { [weak self] in self?.showAbout() },
                quit: { NSApp.terminate(nil) }
            )
        )

        hotKeys.onTrigger = { [weak self] action in
            guard let self, action == .openPanel else { return }
            self.panelWindow.toggle()
        }

        observePreferences()
        observePause()
        log.info("Ablage gestartet, Daten: \(self.context.store.location.root.path, privacy: .public)")
    }

    public func stop() {
        context.monitor?.stop()
        retention.stop()
        linkMetadata.stop()
        ocr.stop()
        panelModel.stop()
    }

    // MARK: PanelHost

    public func showPanel(list: ItemList?) {
        panelWindow.show(list: list)
    }

    public func hidePanel() {
        panelWindow.hide()
    }

    public func openSettings(_ tab: SettingsTab) {
        panelWindow.hide()
        settings.show(tab: tab)
    }

    public func resizePanel(to height: CGFloat, persist: Bool) {
        panelWindow.resize(to: height, persist: persist)
    }

    func showAbout() {
        panelWindow.hide()
        settings.showAbout()
    }

    // MARK: URL scheme

    public func handle(_ url: URL) {
        guard let command = URLCommand(url: url) else {
            log.notice("Unbekannte URL: \(url.absoluteString, privacy: .public)")
            return
        }
        handle(command)
    }

    public func handle(_ command: URLCommand) {
        switch command {
        case .show(let selector):
            let list = selector.flatMap { $0.resolve(in: context.store) }
            panelWindow.show(list: list)
        case .hide:
            panelWindow.hide()
        case .search(let text):
            panelWindow.show()
            panelModel.search.activate()
            panelModel.search.text = text
        case .settings(let tab):
            openSettings(tab ?? .general)
        }
    }

    // MARK: Observing settings

    /// Applies menu bar visibility, global shortcuts and screen sharing whenever the preferences change.
    func observePreferences() {
        let prefs = context.preferences
        withObservationTracking {
            _ = prefs.showInMenuBar
            _ = prefs.openPanelShortcut
            _ = prefs.showDuringScreenSharing
        } onChange: { [weak self] in
            Task { @MainActor in self?.observePreferences() }
        }
        statusItem?.setVisible(prefs.showInMenuBar)
        hotKeys.update(from: prefs)
        panelWindow.applySharingType()
        panelModel.edit.applySharingType()
        panelModel.preview.applySharingType()
    }

    private func observePause() {
        let pause = context.pause
        withObservationTracking {
            _ = pause.pausedUntil
        } onChange: { [weak self] in
            Task { @MainActor in self?.observePause() }
        }
        statusItem?.updateIcon()
    }
}

/// Hidden main menu: gives text fields and other windows (settings, editors) the standard key equivalents.
/// Ablage has no visible menu bar. Items that the user sees nowhere else (⌘H, ⌘W) carry
/// `MenuShortcuts.keyOnlyTag`, so the shortcut recorder does not name them as conflicts.
@MainActor
enum MainMenu {
    static func make(app: AblageApp?) -> NSMenu {
        let main = NSMenu()

        let appMenu = NSMenu(title: "Ablage")
        appMenu.addItem(ActionMenuItem("Über Ablage") { [weak app] in app?.showAbout() })
        appMenu.addItem(.separator())
        appMenu.addItem(ActionMenuItem("Einstellungen\u{A0}…", keyEquivalent: ",") { [weak app] in app?.openSettings(.general) })
        appMenu.addItem(.separator())
        let hide = NSMenuItem(title: "Ablage ausblenden", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        hide.tag = MenuShortcuts.keyOnlyTag
        appMenu.addItem(hide)
        appMenu.addItem(NSMenuItem(title: "Ablage beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        main.addItem(NSMenu.submenuItem("Ablage", menu: appMenu))

        let edit = NSMenu(title: "Bearbeiten")
        edit.addItem(NSMenuItem(title: "Widerrufen", action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Wiederholen", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Ausschneiden", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Kopieren", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Einsetzen", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Alles auswählen", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        main.addItem(NSMenu.submenuItem("Bearbeiten", menu: edit))

        // No Ablage window can be miniaturized, so there is no "Im Dock ablegen" (⌘M).
        let window = NSMenu(title: "Fenster")
        let close = NSMenuItem(title: "Schließen", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        close.tag = MenuShortcuts.keyOnlyTag
        window.addItem(close)
        main.addItem(NSMenu.submenuItem("Fenster", menu: window))
        return main
    }
}
