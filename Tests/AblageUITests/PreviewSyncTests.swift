import AppKit
import Testing
@testable import AblageCore
@testable import AblageUI

/// The open preview stays in step with the panel: selection, search, list switches, copies from the preview.
@Suite("Vorschau: Abgleich mit der Leiste")
@MainActor
struct PreviewSyncTests {
    /// ←/→ step through several selected items and keep the selection.
    @Test func arrowsStepThroughSeveralSelectedItems() async throws {
        let (context, dir) = try makeContext()
        let ids = try insertTexts(["a", "b", "c", "d", "e"], into: context.store)
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        // Strip order: e d c b a. Select e, c and a; the cursor is on e.
        model.click(ids[2], mode: .single)
        model.click(ids[0], mode: .toggle)
        model.click(ids[4], mode: .toggle)
        model.togglePreview()
        let preview = model.preview
        #expect(preview.items.map(\.id) == [ids[4], ids[2], ids[0]])
        #expect(preview.selectedIndex == 0)

        model.perform(.move(1))
        #expect(model.selection == [ids[4], ids[2], ids[0]])
        #expect(preview.items.count == 3)
        #expect(preview.selectedIndex == 1)
        #expect(preview.current?.id == ids[2])
        #expect(model.cursor == ids[2])

        model.perform(.move(1))
        model.perform(.move(1))
        #expect(preview.selectedIndex == 2, "stops at the last selected item")
        model.perform(.move(-1))
        #expect(preview.current?.id == ids[2])
        #expect(model.selection.count == 3)

        // ⇧→ still extends, and with the preview closed → selects the next card as before.
        model.perform(.preview)
        model.perform(.move(1))
        #expect(model.selection == [ids[1]])
        _ = dir
    }

    /// Typing a search moves the preview to the first result; no result closes it.
    @Test func previewFollowsSearch() async throws {
        let (context, dir) = try makeContext()
        let ids = try insertTexts(["Zebra Notiz", "Banane"], into: context.store)
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        #expect(model.selection == [ids[1]])
        model.togglePreview()
        #expect(model.preview.current?.id == ids[1])

        model.search.beginTyping("zebra")
        #expect(model.selection == [ids[0]])
        #expect(model.preview.isVisible)
        #expect(model.preview.current?.id == ids[0])

        model.search.text = "qqqqqq"
        #expect(model.ids.isEmpty)
        #expect(!model.preview.isVisible)
        _ = dir
    }

    /// ⌘→ / ⌘← switch the list and the preview shows the newly selected item.
    @Test func previewFollowsListSwitch() async throws {
        let (context, dir) = try makeContext()
        let ids = try insertTexts(["Zebra Notiz", "Banane"], into: context.store)
        let board = try context.store.createPinboard(name: "Arbeit", color: .blue)
        try context.store.pin([ids[0]], to: board.id)
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        model.togglePreview()
        #expect(model.preview.current?.id == ids[1])

        model.perform(.nextList)
        #expect(model.list == .pinboard(board.id))
        #expect(model.selection == [ids[0]])
        #expect(model.preview.current?.id == ids[0])

        model.perform(.previousList)
        #expect(model.preview.current?.id == ids[1])

        // An empty pinboard closes the preview.
        let empty = try context.store.createPinboard(name: "Leer", color: .green)
        model.show(list: .pinboard(empty.id))
        #expect(!model.preview.isVisible)
        _ = dir
    }

    /// "Kopieren" in the colour preview is an own write: no new item, the preview stays on the colour.
    @Test func colourCopyIsAnOwnWrite() async throws {
        let (context, dir) = try makeContext()
        let store = context.store
        _ = try insertTexts(["älter"], into: store)
        let color = try await store.insert(SnapshotBuilder.color(hex: "#08BC5F")!, options: InsertOptions(source: nil)).item
        _ = try insertTexts(["neuer Text"], into: store)
        let pasteboard = context.pasteService.pasteboard
        defer { pasteboard.releaseGlobally() }
        let monitor = ClipboardMonitor(pasteboard: pasteboard, store: store)
        monitor.sourceAppProvider = { SourceApp(bundleID: "com.apple.TextEdit", name: "TextEdit") }
        let model = PanelModel(context: context)
        model.start()
        defer { model.stop() }
        monitor.onCapture = { model.didCapture($0) }
        model.prepareForShow(list: .history)
        model.select(color.id)
        model.togglePreview()
        #expect(model.preview.current?.id == color.id)
        let countBefore = store.itemIDs(in: .history).count

        model.preview.copyToPasteboard("rgb(8, 188, 95)", of: color)
        #expect(pasteboard.string(forType: .string) == "rgb(8, 188, 95)")
        await monitor.checkNow()
        for _ in 0..<50 { await Task.yield() }

        #expect(store.itemIDs(in: .history).count == countBefore, "no new history item")
        #expect(store.itemIDs(in: .history).first == color.id, "the colour counts as copied again")
        #expect(model.preview.current?.id == color.id)
        #expect(model.selection == [color.id])
        _ = dir
    }
}
