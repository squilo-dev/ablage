import AblageCore
import AppKit
import SwiftUI

/// Snapshot scenes of the app shell (core).
extension SnapshotRegistry {
    static let panelWidth: CGFloat = 1440
    static let desktopAbove: CGFloat = 44

    static func panelSize(_ height: CGFloat) -> CGSize {
        CGSize(width: panelWidth, height: height + 2 * PanelMetrics.screenMargin + desktopAbove)
    }

    static let coreScenes: [SnapshotScene] = [
        SnapshotScene(name: "panel-history", owner: "core", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        SnapshotScene(name: "panel-pinboard", owner: "core", size: panelSize(300)) { env in
            let (context, fixture) = try await env.makeContext()
            let model = env.makePanel(context: context, list: .pinboard(try fixture.pinboard("Arbeit")))
            model.move(by: 1, extend: false)
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        SnapshotScene(name: "panel-empty", owner: "core", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext(populated: false)
            let model = env.makePanel(context: context)
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        SnapshotScene(name: "panel-compact", owner: "core", size: panelSize(170)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            model.move(by: 2, extend: false)
            model.move(by: 2, extend: true)
            return env.desktop(model: model, size: panelSize(170), panelHeight: 170)
        },
        SnapshotScene(name: "panel-compact-small", owner: "core", size: panelSize(148)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            return env.desktop(model: model, size: panelSize(148), panelHeight: 148)
        },
        // ⌘↓: the last card keeps the side padding at the right edge.
        SnapshotScene(name: "panel-last", owner: "core", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            model.selectLast()
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        // → past the right edge: the selected card keeps its margin, the outline stays whole.
        SnapshotScene(name: "panel-scrolled", owner: "core", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            model.move(by: 8, extend: false)
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        SnapshotScene(name: "panel-tall", owner: "core", size: panelSize(420)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            return env.desktop(model: model, size: panelSize(420), panelHeight: 420)
        },
        SnapshotScene(name: "panel-paused", owner: "core", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext()
            context.pause.pause(for: .oneHour)
            let model = env.makePanel(context: context)
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        SnapshotScene(name: "panel-access-hint", owner: "core", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext()
            context.accessStateOverride = .denied
            let model = env.makePanel(context: context)
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        SnapshotScene(name: "panel-delete-prompt", owner: "core", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            model.move(by: 2, extend: true)
            model.perform(.delete)
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        SnapshotScene(name: "accessibility-prompt", owner: "core", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext()
            let safari = SourceApp(bundleID: "com.apple.Safari", name: "Safari")
            let model = env.makePanel(context: context, targetApp: safari)
            model.perform(.paste(plainText: false))
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        SnapshotScene(name: "cards-all-kinds", owner: "core", size: CGSize(width: 1440, height: 540)) { env in
            let (context, fixture) = try await env.makeContext()
            let model = env.makePanel(context: context)
            let keys = ["meeting", "news-link", "color-orange", "protocol", "photo", "files",
                        "long-mail", "swiftui-link", "invoice", "tum-link", "word-rich", "iban"]
            let ids = try keys.map { try fixture.item($0) }
            model.select(ids[1])
            return env.hosting(CardGallery(model: model, ids: ids), size: CGSize(width: 1440, height: 540))
        },
        // Low panels: the questions switch to one row.
        SnapshotScene(name: "accessibility-prompt-compact", owner: "core", size: panelSize(148)) { env in
            let (context, _) = try await env.makeContext()
            let textEdit = SourceApp(bundleID: "com.apple.TextEdit", name: "TextEdit")
            let model = env.makePanel(context: context, targetApp: textEdit)
            model.perform(.paste(plainText: false))
            return env.desktop(model: model, size: panelSize(148), panelHeight: 148)
        },
        SnapshotScene(name: "panel-delete-prompt-compact", owner: "core", size: panelSize(120)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            model.move(by: 2, extend: true)
            model.perform(.delete)
            return env.desktop(model: model, size: panelSize(120), panelHeight: 120)
        },
    ]
}

/// Cards in a grid on the panel background, for checking every kind in detail.
struct CardGallery: View {
    var model: PanelModel
    var ids: [ItemID]

    var body: some View {
        let metrics = PanelMetrics(height: PanelMetrics.defaultHeight)
        let size = metrics.cardSize(stripHeight: 250)
        let items = model.context.store.items(ids)
        let columns = Array(repeating: GridItem(.fixed(size.width), spacing: 18), count: 6)
        ZStack {
            FakeGlass(cornerRadius: 0)
            LazyVGrid(columns: columns, spacing: 22) {
                ForEach(items) { item in
                    CardView(item: item, model: model, size: size, metrics: metrics,
                             isSelected: model.selection.contains(item.id),
                             highlight: [])
                }
            }
            .padding(20)
        }
    }
}
