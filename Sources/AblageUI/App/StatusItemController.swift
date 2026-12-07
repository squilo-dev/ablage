import AblageCore
import AppKit

/// The menu bar icon (SPEC §8): left click toggles the panel, right click (or ⌃-click) opens the menu.
/// The icon bounces on each capture and shows a paused state.
@MainActor
final class StatusItemController: NSObject {
    struct Actions {
        var togglePanel: @MainActor () -> Void
        var openPanel: @MainActor () -> Void
        var openSettings: @MainActor () -> Void
        var showAbout: @MainActor () -> Void
        var quit: @MainActor () -> Void
    }

    private let context: AppContext
    private let hotKeys: HotKeyCenter
    private let actions: Actions
    private var statusItem: NSStatusItem?
    private let iconView = NSImageView()

    static let normalSymbol = "tray.full"
    static let pausedSymbol = "pause.circle"

    init(context: AppContext, hotKeys: HotKeyCenter, actions: Actions) {
        self.context = context
        self.hotKeys = hotKeys
        self.actions = actions
        super.init()
    }

    /// Shows or removes the icon ("In der Menüleiste anzeigen").
    func setVisible(_ visible: Bool) {
        if visible, statusItem == nil {
            install()
        } else if !visible, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.behavior = []
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(buttonClicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.setAccessibilityLabel("Ablage")
        button.toolTip = "Ablage"
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        button.addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: button.centerYAnchor),
        ])
        statusItem = item
        updateIcon()
    }

    /// Normal or paused icon.
    func updateIcon() {
        let paused = context.pause.isPaused
        let symbol = paused ? Self.pausedSymbol : Self.normalSymbol
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: paused ? "Ablage, pausiert" : "Ablage")
        image?.isTemplate = true
        iconView.image = image
        iconView.alphaValue = paused ? 0.6 : 1
        statusItem?.button?.toolTip = paused ? (context.pause.statusText() ?? "Pausiert") : "Ablage"
    }

    /// Short bounce after a capture.
    func animateCapture() {
        guard statusItem != nil, !context.pause.isPaused,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        iconView.addSymbolEffect(.bounce.down, options: .nonRepeating)
    }

    @objc private func buttonClicked() {
        let event = NSApp.currentEvent
        let isMenuClick = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if isMenuClick {
            showMenu()
        } else {
            actions.togglePanel()
        }
    }

    private func showMenu() {
        guard let button = statusItem?.button else { return }
        let menu = makeMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let openShortcut = context.preferences.openPanelShortcut
        let open = ActionMenuItem("Ablage öffnen", symbol: "tray.full") { [actions] in actions.openPanel() }
        if let shortcut = openShortcut, let key = Self.menuKey(for: shortcut) {
            open.keyEquivalent = key
            open.keyEquivalentModifierMask = shortcut.modifierFlags
        }
        menu.addItem(open)
        if let message = hotKeys.failureMessage(for: .openPanel) {
            menu.addItem(NSMenu.infoItem(message))
        }
        menu.addItem(.separator())

        let pause = context.pause
        if pause.isPaused {
            menu.addItem(NSMenu.infoItem(pause.statusText() ?? "Pausiert"))
            menu.addItem(ActionMenuItem("Fortsetzen", symbol: "play.circle") { [weak self] in
                pause.resume()
                self?.updateIcon()
            })
        } else {
            let durations = NSMenu()
            for duration in PauseDuration.allCases {
                durations.addItem(ActionMenuItem(duration.displayName) { [weak self] in
                    pause.pause(for: duration)
                    self?.updateIcon()
                })
            }
            menu.addItem(NSMenu.submenuItem("Pausieren", symbol: "pause.circle", menu: durations))
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Einstellungen\u{A0}…", symbol: "gearshape", keyEquivalent: ",") { [actions] in
            actions.openSettings()
        })
        menu.addItem(ActionMenuItem("Über Ablage", symbol: "info.circle") { [actions] in actions.showAbout() })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Ablage beenden", keyEquivalent: "q") { [actions] in actions.quit() })
        return menu
    }

    /// Key equivalent string for menus (letters lowercase, arrows as function-key characters).
    /// Uses the current keyboard layout, so on QWERTZ the key labelled "Z" shows as Z.
    static func menuKey(for shortcut: KeyboardShortcut, layout: KeyboardLayout = .current) -> String? {
        if let functionKey = KeyboardLayout.functionKeyEquivalent(for: shortcut.keyCode) { return functionKey }
        let name = layout.displayString(for: shortcut).drop { "⌃⌥⇧⌘".contains($0) }
        switch name {
        case "←": return String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        case "→": return String(UnicodeScalar(NSRightArrowFunctionKey)!)
        case "↑": return String(UnicodeScalar(NSUpArrowFunctionKey)!)
        case "↓": return String(UnicodeScalar(NSDownArrowFunctionKey)!)
        default: return name.count == 1 ? name.lowercased() : nil
        }
    }
}
