import AblageCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The settings window "Einstellungen" (⌘,, menu bar, `ablage://settings`) with toolbar tabs, and the
/// "Über Ablage" window.
///
/// Dependencies: `context` (preferences, store, pause, monitor access state) and `hotKeys` (registration
/// failures, `suspend()`/`resume()` while recording a shortcut).
@MainActor
public final class SettingsWindowController: NSObject {
    public let context: AppContext
    public let hotKeys: HotKeyCenter?
    public let model: SettingsModel
    private var window: NSWindow?
    private var aboutWindow: NSWindow?
    private var refreshTimer: Timer?
    private var activationObserver: NSObjectProtocol?
    /// Gives the keyboard back to the previous app when the last of these windows closes.
    let activationReturn = ActivationReturn()

    public init(context: AppContext, hotKeys: HotKeyCenter?) {
        self.context = context
        self.hotKeys = hotKeys
        model = SettingsModel(context: context, hotKeys: hotKeys)
        super.init()
        model.confirm = { [weak self] confirmation in await self?.runConfirmation(confirmation) ?? false }
        model.chooseImportFile = { [weak self] in await self?.choosePasteDatabase() }
    }

    public func show(tab: SettingsTab = .general) {
        let window = self.window ?? makeWindow()
        self.window = window
        select(tab)
        model.refreshStatus()
        startRefreshing()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// "Über Ablage".
    public func showAbout() {
        let window = aboutWindow ?? makeAboutWindow()
        aboutWindow = window
        NSApp.activate()
        if !window.isVisible { window.center() }
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: Window

    func makeWindow() -> NSWindow {
        let controller = NSHostingController(rootView: SettingsView(model: model))
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("local.ablage.settings")
        window.delegate = self
        let toolbar = NSToolbar(identifier: "local.ablage.settings.toolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .preference
        window.title = model.tab.title
        window.center()
        return window
    }

    private func select(_ tab: SettingsTab) {
        model.tab = tab
        window?.title = tab.title
        window?.toolbar?.selectedItemIdentifier = Self.identifier(for: tab)
    }

    @objc private func toolbarItemClicked(_ sender: NSToolbarItem) {
        guard let tab = SettingsTab(rawValue: sender.itemIdentifier.rawValue) else { return }
        select(tab)
    }

    static func identifier(for tab: SettingsTab) -> NSToolbarItem.Identifier {
        NSToolbarItem.Identifier(tab.rawValue)
    }

    func makeAboutWindow() -> NSWindow {
        let view = AboutView(icon: AboutView.appIcon, version: AboutView.versionText())
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "Über Ablage"
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.delegate = self
        return window
    }

    // MARK: Live status

    /// Accessibility, login item and pasteboard access have no reliable change notification: poll while open.
    private func startRefreshing() {
        if refreshTimer == nil {
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.model.refreshStatus() }
            }
            RunLoop.main.add(timer, forMode: .common)
            refreshTimer = timer
        }
        if activationObserver == nil {
            activationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.model.refreshStatus() }
            }
        }
    }

    private func stopRefreshing() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
    }

    // MARK: Dialogs

    private func runConfirmation(_ confirmation: SettingsConfirmation) async -> Bool {
        model.recorder.cancel()
        guard let window, window.isVisible else { return false }
        let alert = Self.makeAlert(for: confirmation)
        let response = await alert.beginSheetModal(for: window)
        return response == .alertFirstButtonReturn
    }

    static func makeAlert(for confirmation: SettingsConfirmation) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = confirmation.isDestructive ? .warning : .informational
        alert.messageText = confirmation.title
        alert.informativeText = confirmation.message
        let confirm = alert.addButton(withTitle: confirmation.confirmTitle)
        confirm.hasDestructiveAction = confirmation.isDestructive
        alert.addButton(withTitle: "Abbrechen")
        alert.disableHyphenation()
        return alert
    }

    /// Open panel for Paste's `db.sqlite`. Only the path is returned; reading is up to the Core importer.
    private func choosePasteDatabase() async -> URL? {
        guard let window else { return nil }
        let panel = NSOpenPanel()
        panel.title = "Paste-Datenbank wählen"
        panel.message = "Die Datei db.sqlite von Paste wählen."
        panel.prompt = "Importieren"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        panel.showsHiddenFiles = true
        if let sqlite = UTType(filenameExtension: "sqlite") { panel.allowedContentTypes = [sqlite] }
        panel.directoryURL = PasteStoreLocation.suggestedDirectory()
        let response = await panel.beginSheetModal(for: window)
        return response == .OK ? panel.url : nil
    }
}

// MARK: - NSWindowDelegate

extension SettingsWindowController: NSWindowDelegate {
    public func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window || closing === aboutWindow else {
            return
        }
        if closing === window {
            model.recorder.cancel()
            stopRefreshing()
        }
        activationReturn.windowDidClose { [weak self] in self?.hasOpenWindow ?? false }
    }

    /// Einstellungen or Über Ablage is on screen.
    var hasOpenWindow: Bool {
        window?.isVisible == true || aboutWindow?.isVisible == true
    }

    public func windowDidResignKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window, window?.attachedSheet == nil else { return }
        model.recorder.cancel()
    }
}

// MARK: - NSToolbarDelegate

extension SettingsWindowController: NSToolbarDelegate {
    public func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard let tab = SettingsTab(rawValue: itemIdentifier.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = tab.title
        item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
        item.target = self
        item.action = #selector(toolbarItemClicked(_:))
        return item
    }

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(Self.identifier(for:))
    }

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(Self.identifier(for:))
    }

    public func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(Self.identifier(for:))
    }
}

/// Where Paste keeps its database, for the open panel's start folder. Only checks that a folder exists;
/// nothing in it is read here.
enum PasteStoreLocation {
    static func candidates(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        return [
            support.appendingPathComponent("com.wiheads.paste-setapp", isDirectory: true),
            home.appendingPathComponent(
                "Library/Containers/com.wiheads.paste/Data/Library/Application Support/com.wiheads.paste",
                isDirectory: true
            ),
            support.appendingPathComponent("com.wiheads.paste", isDirectory: true),
        ]
    }

    static func suggestedDirectory(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        var isDirectory: ObjCBool = false
        for url in candidates(home: home)
        where FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue {
            return url
        }
        return home.appendingPathComponent("Library/Application Support", isDirectory: true)
    }
}

extension NSAlert {
    /// NSAlert sets its informative text in the body text style, and text style fonts hyphenate German text
    /// automatically ("blei-ben"); neither the paragraph style nor `lineBreakStrategy` turns that off. The
    /// regular system font of the same size looks the same and does not hyphenate. Lays the alert out, swaps
    /// the font and lays it out again, so the text field and the window grow if a line more is needed.
    func disableHyphenation() {
        layout()
        guard let field = Self.informativeField(in: window.contentView, text: informativeText) else { return }
        let text = NSMutableAttributedString(attributedString: field.attributedStringValue)
        let range = NSRange(location: 0, length: text.length)
        text.enumerateAttribute(.font, in: range) { value, run, _ in
            guard let font = value as? NSFont else { return }
            text.addAttribute(.font, value: NSFont.systemFont(ofSize: font.pointSize), range: run)
        }
        field.attributedStringValue = text
        layout()
    }

    /// The text field that shows `informativeText`.
    static func informativeField(in view: NSView?, text: String) -> NSTextField? {
        guard let view, !text.isEmpty else { return nil }
        if let field = view as? NSTextField, field.stringValue == text { return field }
        for subview in view.subviews {
            if let field = informativeField(in: subview, text: text) { return field }
        }
        return nil
    }
}
