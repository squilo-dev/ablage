import AblageCore
import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Snapshot scenes of the settings. Names start with "settings-".
///
/// The scenes render the real settings window (title bar, toolbar tabs, SwiftUI content) into a bitmap and place
/// it on a plain backdrop, so the toolbar and window chrome are checked too.
extension SnapshotRegistry {
    static let settingsSceneSize = CGSize(width: 680, height: 860)

    static let settingsScenes: [SnapshotScene] = [
        settingsScene("settings-general", tab: .general) { model, _ in
            model.loginItem = FakeLoginItem(status: .enabled)
            model.accessibilityCheck = { true }
        },
        settingsScene("settings-general-hinweise", tab: .general) { model, context in
            model.loginItem = FakeLoginItem(status: .requiresApproval)
            context.preferences.showInMenuBar = false
            context.preferences.openPanelShortcut = nil
            context.preferences.soundEffects = true
            context.preferences.accessibilityPromptSuppressed = true
        },
        settingsScene("settings-general-zwischenablage", tab: .general) { model, context in
            model.loginItem = FakeLoginItem(status: .unavailable)
            context.preferences.pasteMode = .clipboard
            context.preferences.alwaysPlainText = true
            context.preferences.retention = .year
        },
        settingsScene("settings-shortcuts", tab: .shortcuts) { _, _ in },
        settingsScene("settings-shortcuts-paste", tab: .shortcuts) { model, _ in
            model.findRunningHotKeyApp = { "Paste" }
        },
        settingsScene("settings-shortcuts-konflikte", tab: .shortcuts, hotKeysDisabled: true) { model, context in
            model.hotKeys?.update(from: context.preferences)
            model.hotKeys?.problems[.openPanel] = .notRegistered(OSStatus(eventHotKeyExistsErr))
            model.finishRecording(.previousList, .shortcut(KeyboardShortcut(keyCode: 8, modifiers: [.command])))
            context.preferences.nextListShortcut = KeyboardShortcut(keyCode: 125, modifiers: [.command, .option])
            model.recorder.installsMonitor = false
            model.recorder.start(.nextList)
            model.recorder.heldModifiers = [.shift, .command]
        },
        settingsScene("settings-privacy", tab: .privacy) { _, context in
            context.accessStateOverride = .allowed
        },
        settingsScene("settings-privacy-gesperrt", tab: .privacy) { _, context in
            context.accessStateOverride = .denied
            context.preferences.showDuringScreenSharing = true
            context.preferences.linkPreviews = false
        },
        settingsScene("settings-data", tab: .data) { model, _ in
            await model.loadStats()
        },
        settingsScene("settings-data-import", tab: .data) { model, _ in
            model.importer = FixtureImporter(report: FixtureImporter.sampleReport)
            await model.runImport(at: URL(fileURLWithPath: "/dev/null"))
        },
        settingsScene("settings-data-importfehler", tab: .data) { model, _ in
            model.importer = FixtureImporter(error: PasteImportError.storeNotFound("~/Downloads/db.sqlite"))
            await model.runImport(at: URL(fileURLWithPath: "/dev/null"))
        },
        SnapshotScene(name: "settings-about", owner: "settings", size: CGSize(width: 420, height: 380)) { env in
            let view = AboutView(icon: SettingsSnapshot.appIcon(), version: "Version 1.0 (1)")
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            return try await SettingsSnapshot.backdrop(window: window, size: CGSize(width: 420, height: 380))
        },
        SnapshotScene(name: "settings-confirm-retention", owner: "settings", size: CGSize(width: 520, height: 360)) { _ in
            let alert = SettingsWindowController.makeAlert(for: .reduceRetention(.week, affected: 42))
            alert.icon = SettingsSnapshot.appIcon()
            return try await SettingsSnapshot.backdrop(alert: alert, size: CGSize(width: 520, height: 360))
        },
        SnapshotScene(name: "settings-confirm-erase", owner: "settings", size: CGSize(width: 520, height: 360)) { _ in
            let alert = SettingsWindowController.makeAlert(for: .eraseHistory)
            alert.icon = SettingsSnapshot.appIcon()
            return try await SettingsSnapshot.backdrop(alert: alert, size: CGSize(width: 520, height: 360))
        },
    ]

    static func settingsScene(
        _ name: String,
        tab: SettingsTab,
        hotKeysDisabled: Bool = false,
        configure: @escaping @MainActor @Sendable (SettingsModel, AppContext) async throws -> Void
    ) -> SnapshotScene {
        SnapshotScene(name: name, owner: "settings", size: settingsSceneSize) { env in
            let (context, _) = try await env.makeContext()
            let hotKeys = hotKeysDisabled ? HotKeyCenter(disabled: true) : nil
            let controller = SettingsWindowController(context: context, hotKeys: hotKeys)
            let model = controller.model
            model.loginItem = FakeLoginItem(status: .disabled)
            model.tab = tab
            try await configure(model, context)
            model.refreshStatus()
            let window = controller.makeWindow()
            window.title = tab.title
            window.toolbar?.selectedItemIdentifier = SettingsWindowController.identifier(for: tab)
            return try await SettingsSnapshot.backdrop(window: window, size: settingsSceneSize)
        }
    }
}

/// Renders a window (frame view with title bar and toolbar) into an image on a neutral backdrop.
@MainActor
enum SettingsSnapshot {
    static func backdrop(window: NSWindow, size: CGSize) async throws -> NSView {
        let image = try await render(window: window)
        return container(image: image, size: size)
    }

    static func backdrop(alert: NSAlert, size: CGSize) async throws -> NSView {
        alert.layout()
        let image = try await render(window: alert.window)
        return container(image: image, size: size)
    }

    /// The Ablage icon from the repository (`icon/Ablage.icns` above the build folder). A bare executable has no
    /// bundle icon, so dialogs and "Über Ablage" would otherwise show the generic one.
    static func appIcon() -> NSImage {
        var url = Bundle.main.executableURL?.deletingLastPathComponent()
        for _ in 0..<6 {
            guard let current = url else { break }
            let candidate = current.appendingPathComponent("icon/Ablage.icns")
            if let image = NSImage(contentsOf: candidate) { return image }
            url = current.deletingLastPathComponent()
        }
        return AboutView.appIcon
    }

    static func render(window: NSWindow) async throws -> NSImage {
        window.appearance = NSApp.appearance
        guard let frameView = window.contentView?.superview else { throw SnapshotError.renderFailed }
        for _ in 0..<5 {
            window.contentView?.layoutSubtreeIfNeeded()
            frameView.layoutSubtreeIfNeeded()
            frameView.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }
        let bounds = frameView.bounds
        guard let rep = frameView.bitmapImageRepForCachingDisplay(in: bounds) else { throw SnapshotError.renderFailed }
        frameView.cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        return image
    }

    private static func container(image: NSImage, size: CGSize) -> NSView {
        let root = NSView(frame: CGRect(origin: .zero, size: size))
        root.wantsLayer = true
        let dark = NSApp.appearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        root.layer?.backgroundColor = (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.86, alpha: 1)).cgColor
        let imageView = NSImageView(image: image)
        imageView.imageScaling = .scaleNone
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 12
        imageView.layer?.masksToBounds = true
        let origin = CGPoint(x: (size.width - image.size.width) / 2, y: size.height - image.size.height - 24)
        imageView.frame = CGRect(origin: origin, size: image.size)
        root.addSubview(imageView)
        return root
    }
}

/// Importer stub for the import scenes and tests: returns a fixed report or throws.
@MainActor
struct FixtureImporter: PasteImporting {
    var report: PasteImportReport?
    var error: Error?

    init(report: PasteImportReport) { self.report = report }
    init(error: Error) { self.error = error }

    func importStore(at url: URL, into store: ItemStore, dryRun: Bool) async throws -> PasteImportReport {
        if let error { throw error }
        return report ?? PasteImportReport(dryRun: dryRun)
    }

    static let sampleReport = PasteImportReport(
        dryRun: false,
        importedByKind: [.text: 268, .link: 41, .image: 22, .file: 6, .color: 3],
        alreadyImported: 0,
        merged: 2,
        pinboardsCreated: 2,
        pinboardsExisting: 0,
        skipped: ["unbekanntes Format": 1],
        sourceItems: 343,
        sourceByKind: [.text: 269, .link: 42, .image: 22, .file: 7, .color: 3],
        sourceInHistory: 340,
        sourcePinboards: [.init(name: "Arbeit", count: 5), .init(name: "Uni", count: 3)],
        appsAdded: 18
    )
}
