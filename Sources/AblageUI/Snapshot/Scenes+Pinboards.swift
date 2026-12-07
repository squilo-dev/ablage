import AblageCore
import AppKit

/// Snapshot scenes of the pinboards. Add scenes here; names should start with "pinboards-".
/// The "Anheften an ▸" submenu and the tab menu are `NSMenu`s and cannot be rendered offscreen; their
/// entries are covered by `PinboardControllerTests`.
extension SnapshotRegistry {
    static let pinboardsScenes: [SnapshotScene] = [
        // Several pinboards, Verlauf selected, pinned cards show their pinboard dot.
        SnapshotScene(name: "pinboards-tabs", owner: "pinboards", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext()
            try addPinboards(["Reise": .purple, "Code": .teal, "Rezepte": .pink], to: context.store)
            let model = env.makePanel(context: context)
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        // A pinboard shown, two cards selected, the insertion line of a card drag after the second card.
        SnapshotScene(name: "pinboards-list", owner: "pinboards", size: panelSize(300)) { env in
            let (context, fixture) = try await env.makeContext()
            let model = env.makePanel(context: context, list: .pinboard(try fixture.pinboard("Arbeit")))
            model.move(by: 1, extend: true)
            model.pinboards.insertion = CardInsertion(itemID: model.ids[1], after: true)
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        SnapshotScene(name: "pinboards-empty", owner: "pinboards", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext()
            let board = try context.store.createPinboard(name: "Reise", color: .purple)
            let model = env.makePanel(context: context, list: .pinboard(board.id))
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        SnapshotScene(name: "pinboards-new-sheet", owner: "pinboards", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            model.perform(.newPinboard)
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        SnapshotScene(name: "pinboards-edit-sheet", owner: "pinboards", size: panelSize(300)) { env in
            let (context, fixture) = try await env.makeContext()
            let arbeit = try fixture.pinboard("Arbeit")
            let model = env.makePanel(context: context, list: .pinboard(arbeit))
            model.pinboards.beginEdit(arbeit)
            model.pinboards.draft?.name = "Arbeit 2027"
            model.pinboards.draft?.color = .purple
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        SnapshotScene(name: "pinboards-delete", owner: "pinboards", size: panelSize(300)) { env in
            let (context, fixture) = try await env.makeContext()
            let uni = try fixture.pinboard("Uni")
            let model = env.makePanel(context: context, list: .pinboard(uni))
            model.pinboards.requestDelete(uni)
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        // Inline rename on the "Uni" tab.
        SnapshotScene(name: "pinboards-rename", owner: "pinboards", size: panelSize(300)) { env in
            let (context, fixture) = try await env.makeContext()
            let uni = try fixture.pinboard("Uni")
            let model = env.makePanel(context: context, list: .pinboard(uni))
            model.pinboards.beginRename(uni)
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        // "Arbeit" dragged to the right past "Uni"; cards hovering over "Privat" (drop target).
        SnapshotScene(name: "pinboards-drag", owner: "pinboards", size: panelSize(300)) { env in
            let (context, fixture) = try await env.makeContext()
            let model = env.makePanel(context: context)
            // Measured widths of the tabs (the render measures them only after the first pass).
            model.pinboards.tabWidths = [
                try fixture.pinboard("Arbeit"): 73, try fixture.pinboard("Uni"): 62, try fixture.pinboard("Privat"): 76,
            ]
            model.pinboards.beginTabDrag(try fixture.pinboard("Arbeit"))
            model.pinboards.updateTabDrag(80)
            model.pinboards.dropTarget = .pinboard(try fixture.pinboard("Privat"))
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        // Many pinboards: the tabs scroll instead of covering the search field.
        SnapshotScene(name: "pinboards-many", owner: "pinboards", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext()
            try addPinboards([
                "Reise": .purple, "Code": .teal, "Rezepte": .pink, "Bewerbungen": .red, "Masterarbeit": .yellow,
                "Steuer 2026": .gray, "Wohnung": .green, "Geschenkideen": .orange, "Lesen": .blue,
            ], to: context.store)
            let model = env.makePanel(context: context)
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        // Low panel: the sheet uses one row; cards show the pinboard dot in the corner.
        SnapshotScene(name: "pinboards-compact-sheet", owner: "pinboards", size: panelSize(170)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            model.pinboards.beginNewPinboard(pinning: [])
            model.pinboards.draft?.name = "Reise"
            return env.desktop(model: model, size: panelSize(170), panelHeight: 170)
        },
        SnapshotScene(name: "pinboards-compact-delete", owner: "pinboards", size: panelSize(120)) { env in
            let (context, fixture) = try await env.makeContext()
            let model = env.makePanel(context: context)
            model.pinboards.requestDelete(try fixture.pinboard("Arbeit"))
            return env.desktop(model: model, size: panelSize(120), panelHeight: 120)
        },
        SnapshotScene(name: "pinboards-compact-dots", owner: "pinboards", size: panelSize(170)) { env in
            let (context, fixture) = try await env.makeContext()
            let model = env.makePanel(context: context, list: .pinboard(try fixture.pinboard("Uni")))
            return env.desktop(model: model, size: panelSize(170), panelHeight: 170)
        },
    ]

    @MainActor
    private static func addPinboards(_ boards: KeyValuePairs<String, PinboardColor>, to store: ItemStore) throws {
        for (name, color) in boards { try store.createPinboard(name: name, color: color) }
    }
}
