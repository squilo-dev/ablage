import AppKit
import Testing
@testable import AblageCore
@testable import AblageUI

/// The panel loads items in pages and keeps only a few of them: ⌘A, ⌘O, Space and long navigation must
/// not leave the whole list in memory, and reloads must not re-read everything ever loaded.
@Suite("PanelModel: geladene Einträge")
@MainActor
struct PanelLoadingTests {
    /// More pages than the panel keeps loaded.
    static let count = 420
    /// Upper bound for loaded items, independent of the implementation constant (6 pages of 60).
    static let bound = 6 * PanelModel.pageSize

    private func makeModel() throws -> (PanelModel, TempDir) {
        let (context, dir) = try makeContext()
        _ = try insertTexts((0..<Self.count).map { "Eintrag \($0)" }, into: context.store)
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        return (model, dir)
    }

    @Test func selectAllReadsItemsWithoutKeepingThem() throws {
        let (model, dir) = try makeModel()
        model.selectAll()
        let selected = model.selectedItems
        #expect(selected.count == Self.count)
        #expect(selected.map(\.id) == model.ids)
        #expect(model.primarySelection?.id == model.ids.first)
        #expect(model.items.count <= PanelModel.pageSize)

        // Opening again and a reload (copy while open) stay at the first page.
        model.didHide()
        model.prepareForShow(list: .history)
        #expect(model.items.count <= PanelModel.pageSize)
        _ = dir
    }

    @Test func previewOfTheWholeListKeepsThePanelSmall() throws {
        let (model, dir) = try makeModel()
        model.selectAll()
        model.togglePreview()
        #expect(model.preview.items.count == Self.count)
        #expect(model.preview.current?.id == model.ids.first)
        #expect(model.items.count <= PanelModel.pageSize)

        // A store change while the preview is open: the selection stays, the preview keeps its items and shows
        // the newer copy of the item the panel holds.
        try model.context.store.setTitle("Umbenannt", for: model.ids[0])
        model.reload()
        model.preview.panelSelectionDidChange()
        #expect(model.preview.items.count == Self.count)
        #expect(model.preview.current?.title == "Umbenannt")
        #expect(model.items.count <= Self.bound)

        model.preview.close()
        #expect(model.preview.items.isEmpty)
        _ = dir
    }

    @Test func primarySelectionDoesNotLoadTheWholeSelection() throws {
        let (model, dir) = try makeModel()
        model.selectAll()
        // Cursor item toggled off: the first selected item is the primary one.
        model.click(model.ids[0], mode: .toggle)
        #expect(model.primarySelection?.id == model.ids[1])
        #expect(model.items.count <= PanelModel.pageSize)
        _ = dir
    }

    @Test func navigationKeepsTheLoadedWindowSmall() throws {
        let (model, dir) = try makeModel()
        var largest = 0
        for _ in 0..<(Self.count - 1) {
            model.move(by: 1, extend: false)
            largest = max(largest, model.items.count)
            let cursor = try #require(model.cursor)
            #expect(model.item(cursor) != nil)
        }
        #expect(model.cursor == model.ids.last)
        #expect(largest <= Self.bound)

        // A store change reloads only what is loaded, and the cursor item stays loaded.
        model.reload()
        #expect(model.items.count <= Self.bound)
        #expect(model.item(try #require(model.cursor)) != nil)
        #expect(model.item(model.ids[0]) != nil)
        _ = dir
    }

    @Test func hidingReleasesLoadedItems() throws {
        let (model, dir) = try makeModel()
        model.selectLast()
        model.ensureLoaded(index: 200)
        model.ensureLoaded(index: 100)
        #expect(model.items.count > PanelModel.pageSize)
        model.didHide()
        #expect(model.items.count <= PanelModel.pageSize)
        model.prepareForShow(list: .history)
        #expect(model.item(model.ids[0]) != nil)
        _ = dir
    }

    @Test func scrolledPagesStayLoadedAcrossReloads() throws {
        let (model, dir) = try makeModel()
        // The strip scrolled (trackpad) to the middle, the cursor stays at the first card.
        model.ensureLoaded(index: 240)
        model.ensureLoaded(index: 250)
        let visible = model.ids[240..<260]
        // A copy while the panel is open shifts every position by one.
        _ = try insertTexts(["neu"], into: model.context.store)
        model.reload()
        for id in visible { #expect(model.item(id) != nil) }
        #expect(model.items.count <= Self.bound)
        _ = dir
    }
}
