import AblageCore
import AppKit
import SwiftUI

/// Snapshot scenes of the preview: the preview of each kind above the panel on a 1440 × 900 desktop.
extension SnapshotRegistry {
    static let previewDesktopSize = CGSize(width: 1440, height: 900)
    static let previewPanelHeight: CGFloat = 300

    static let previewScenes: [SnapshotScene] = [
        previewScene("preview-text", item: "long-mail"),
        previewScene("preview-rich-text", item: "protocol"),
        previewScene("preview-image", item: "photo"),
        previewScene("preview-link", item: "news-link"),
        previewScene("preview-link-plain", item: "swiftui-link"),
        previewScene("preview-file", item: "invoice"),
        previewScene("preview-files", item: "files"),
        previewScene("preview-color", item: "color-orange"),
        SnapshotScene(name: "preview-unavailable", owner: "preview", size: previewDesktopSize) { env in
            let (context, _) = try await env.makeContext()
            let unknown = PasteboardSnapshot(items: [PasteboardSnapshot.Item(representations: [
                .init(type: "com.example.private-clipboard-format", data: Data([0x01, 0x02, 0x03, 0x04])),
            ])])
            let finder = SourceApp(bundleID: "com.apple.finder", name: "Finder")
            let id = try await context.store.insert(unknown, options: InsertOptions(
                source: finder, createdAt: context.now(), lastCopiedAt: context.now(), deduplicate: false
            )).item.id
            return try await previewDesktop(env: env, context: context, select: [id])
        },
        SnapshotScene(name: "preview-multiple", owner: "preview", size: previewDesktopSize) { env in
            let (context, fixture) = try await env.makeContext()
            let ids = try ["meeting", "news-link", "color-orange"].map { try fixture.item($0) }
            return try await previewDesktop(env: env, context: context, select: ids, cursor: ids[1])
        },
    ]

    static func previewScene(_ name: String, item key: String) -> SnapshotScene {
        SnapshotScene(name: name, owner: "preview", size: previewDesktopSize) { env in
            let (context, fixture) = try await env.makeContext()
            return try await previewDesktop(env: env, context: context, select: [try fixture.item(key)])
        }
    }

    /// Panel with `select` selected (cursor on `cursor` or the first id) and the preview open above it.
    @MainActor
    static func previewDesktop(env: SnapshotEnvironment, context: AppContext, select ids: [ItemID],
                               cursor: ItemID? = nil) async throws -> NSView {
        let model = env.makePanel(context: context)
        guard let first = ids.first else { throw SnapshotError.renderFailed }
        model.select(first, leading: true)
        for id in ids.dropFirst() { model.click(id, mode: .toggle) }
        if let cursor { model.click(cursor, mode: .toggle); model.click(cursor, mode: .toggle) }
        model.togglePreview()
        await model.preview.waitUntilLoaded()
        guard let item = model.preview.current else { throw SnapshotError.missingFixture("Vorschau") }
        let size = previewDesktopSize
        let panelFrame = CGRect(x: PanelMetrics.screenMargin, y: PanelMetrics.screenMargin,
                                width: size.width - 2 * PanelMetrics.screenMargin, height: previewPanelHeight)
        let frame = PreviewLayout.frame(
            ideal: PreviewLayout.idealSize(for: item, scale: 2),
            visible: CGRect(origin: .zero, size: size), panel: panelFrame
        )
        return env.hosting(PreviewSnapshotDesktop(model: model, frame: frame, desktopHeight: size.height), size: size)
    }
}

/// The panel on the fake desktop with the preview window drawn at `frame` (screen coordinates, origin bottom left).
struct PreviewSnapshotDesktop: View {
    var model: PanelModel
    var frame: CGRect
    var desktopHeight: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            SnapshotDesktop(panelHeight: SnapshotRegistry.previewPanelHeight) { PanelView(model: model) }
            PreviewView(controller: model.preview)
                .frame(width: frame.width, height: frame.height)
                .background(FakeGlass(cornerRadius: PreviewLayout.cornerRadius))
                .clipShape(.rect(cornerRadius: PreviewLayout.cornerRadius, style: .continuous))
                .shadow(color: .black.opacity(0.28), radius: 20, y: 6)
                .offset(x: frame.minX, y: desktopHeight - frame.maxY)
        }
    }
}
