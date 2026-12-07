import AblageCore
import AppKit
import SwiftUI

/// Fixture access for scenes: temporary stores with realistic data, panels in a fake desktop.
@MainActor
public final class SnapshotEnvironment {
    public let appearance: SnapshotAppearance
    /// Scratch folder of this scene (deleted afterwards).
    public let directory: URL
    private(set) var contexts: [AppContext] = []
    private var counter = 0

    init(appearance: SnapshotAppearance, directory: URL) {
        self.appearance = appearance
        self.directory = directory
    }

    /// A context over a new store. `populated` fills it with the standard fixture (~30 items, 3 pinboards).
    public func makeContext(populated: Bool = true) async throws -> (AppContext, SnapshotFixture) {
        counter += 1
        let root = directory.appendingPathComponent("store-\(counter)", isDirectory: true)
        let store = try ItemStore(location: DataLocation(root: root))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Path-based suite inside the scratch folder: nothing lands in ~/Library/Preferences.
        let defaults = UserDefaults(suiteName: root.appendingPathComponent("preferences").path) ?? .standard
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("local.ablage.snapshot.\(UUID().uuidString)"))
        let context = AppContext(
            environment: AblageEnvironment(dataDirectory: root, pasteboardName: pasteboard.name.rawValue, hotKeysDisabled: true),
            store: store, defaults: defaults, pasteboard: pasteboard, monitorEnabled: false, isSnapshot: true
        )
        context.pasteService.isAccessibilityTrusted = { false }
        context.pasteService.postKeystroke = { false }
        // Whole seconds: the store keeps REAL seconds since 1970, so a fractional clock comes back a few ns off
        // and "vor 4 Min." would flip to "vor 3 Min." between renders.
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        context.now = { now }
        let fixture = populated
            ? try await SnapshotFixture.populate(store: store, filesDirectory: root.appendingPathComponent("files"), now: now)
            : SnapshotFixture()
        contexts.append(context)
        return (context, fixture)
    }

    /// A panel model showing `list`, prepared like an opened panel.
    public func makePanel(context: AppContext, list: ItemList = .history, targetApp: SourceApp? = nil) -> PanelModel {
        let model = PanelModel(context: context)
        model.prepareForShow(list: list, targetApp: targetApp)
        return model
    }

    /// The panel on a fake desktop, as wide as the scene, `panelHeight` tall.
    public func desktop(model: PanelModel, size: CGSize, panelHeight: CGFloat) -> NSView {
        hosting(SnapshotDesktop(panelHeight: panelHeight) { PanelView(model: model) }, size: size)
    }

    /// Any SwiftUI view as an NSView of the scene size.
    public func hosting<V: View>(_ view: V, size: CGSize) -> NSView {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        return host
    }

    /// Loads every image and rich text the cards need, so the render does not depend on async view tasks.
    func preload() async {
        for context in contexts {
            let store = context.store
            let images = context.images
            for id in store.itemIDs(in: .history) + store.pinboards.flatMap({ store.itemIDs(in: .pinboard($0.id)) }) {
                guard let item = store.item(id) else { continue }
                if let ref = item.thumbnailRef { _ = await images.image(.blob(ref)) }
                if let ref = item.linkImageRef { _ = await images.image(.blob(ref)) }
                if let ref = item.linkIconRef { _ = await images.image(.blob(ref)) }
                if item.kind == .file, item.fileURLs.count == 1, let url = item.fileURLs.first {
                    _ = await images.image(.quickLook(path: url.path, side: 256))
                }
                if item.isRichText {
                    _ = await images.richText(for: item, baseSize: 12)
                }
            }
            await images.waitUntilIdle()
        }
    }
}

/// Renders scenes to PNG files (@2x) in light and dark.
@MainActor
public enum SnapshotRunner {
    public static func run(directory: String, sceneName: String?, appearances: [SnapshotAppearance]) async -> Int32 {
        let outDir = URL(fileURLWithPath: (directory as NSString).expandingTildeInPath, isDirectory: true)
        let scenes: [SnapshotScene]
        if let sceneName {
            guard let scene = SnapshotRegistry.scene(named: sceneName) else {
                CommandLineRunner.printError("Unbekannte Szene: \(sceneName). Vorhanden: "
                    + SnapshotRegistry.all.map(\.name).joined(separator: ", "))
                return 2
            }
            scenes = [scene]
        } else {
            scenes = SnapshotRegistry.all
        }
        let names = SnapshotRegistry.all.map(\.name)
        if Set(names).count != names.count {
            CommandLineRunner.printError("Doppelte Szenennamen: \(names)")
            return 2
        }
        do {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        } catch {
            CommandLineRunner.printError("Ordner nicht anlegbar: \(error)")
            return 1
        }
        let scratchRoot = scratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratchRoot) }

        var failures = 0
        for scene in scenes {
            for appearance in appearances {
                let file = outDir.appendingPathComponent("\(scene.name)-\(appearance.rawValue).png")
                do {
                    let sceneDir = scratchRoot.appendingPathComponent("\(scene.name)-\(appearance.rawValue)", isDirectory: true)
                    try await render(scene, appearance: appearance, scratch: sceneDir, to: file)
                    print(file.path)
                } catch {
                    failures += 1
                    CommandLineRunner.printError("\(scene.name) (\(appearance.rawValue)): \(error)")
                }
            }
        }
        return failures == 0 ? 0 : 1
    }

    static func render(_ scene: SnapshotScene, appearance: SnapshotAppearance, scratch: URL, to file: URL) async throws {
        let nsAppearance = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
        let previous = NSApp.appearance
        NSApp.appearance = nsAppearance
        defer { NSApp.appearance = previous }

        let environment = SnapshotEnvironment(appearance: appearance, directory: scratch)
        let view = try await scene.make(environment)
        await environment.preload()

        let rect = CGRect(origin: .zero, size: scene.size)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = nsAppearance
        window.contentView = view
        view.frame = rect
        for _ in 0..<4 {
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
            for context in environment.contexts { await context.images.waitUntilIdle() }
        }
        view.layoutSubtreeIfNeeded()

        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(rect.width * scale), pixelsHigh: Int(rect.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { throw SnapshotError.renderFailed }
        rep.size = rect.size
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw SnapshotError.renderFailed }
        try png.write(to: file, options: .atomic)
        window.contentView = nil
        for context in environment.contexts { context.pasteService.pasteboard.releaseGlobally() }
    }

    private static func scratchDirectory() -> URL {
        let env = ProcessInfo.processInfo.environment
        let base = env["ABLAGE_TEST_TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ablage-snapshot-\(UUID().uuidString)", isDirectory: true)
    }
}

public enum SnapshotError: Error, CustomStringConvertible {
    case renderFailed
    case missingFixture(String)

    public var description: String {
        switch self {
        case .renderFailed: "Rendern fehlgeschlagen"
        case .missingFixture(let name): "Fixture fehlt: \(name)"
        }
    }
}
