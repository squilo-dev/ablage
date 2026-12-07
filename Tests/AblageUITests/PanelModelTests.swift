import AppKit
import Testing
@testable import AblageCore
@testable import AblageUI

@Suite("PanelModel")
@MainActor
struct PanelModelTests {
    /// Five items; `ids` in display order (newest first): e, d, c, b, a.
    private func makeModel() throws -> (PanelModel, [ItemID], TempDir) {
        let (context, dir) = try makeContext()
        let inserted = try insertTexts(["a", "b", "c", "d", "e"], into: context.store)
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        return (model, Array(inserted.reversed()), dir)
    }

    @Test func opensWithFirstItemSelected() throws {
        let (model, ids, dir) = try makeModel()
        #expect(model.ids == ids)
        #expect(model.selection == [ids[0]])
        #expect(model.cursor == ids[0])
        #expect(model.isVisible)
        #expect(model.scrollTarget?.placement == .start)
        _ = dir
    }

    @Test func clickModes() throws {
        let (model, ids, dir) = try makeModel()
        model.click(ids[1], mode: .single)
        #expect(model.selection == [ids[1]])
        model.click(ids[3], mode: .range)
        #expect(model.selection == Set(ids[1...3]))
        #expect(model.orderedSelection == Array(ids[1...3]))
        model.click(ids[2], mode: .toggle)
        #expect(model.selection == [ids[1], ids[3]])
        model.click(ids[0], mode: .toggle)
        #expect(model.orderedSelection == [ids[0], ids[1], ids[3]])
        // Range from the last toggled item (anchor).
        model.click(ids[4], mode: .range)
        #expect(model.selection == Set(ids[0...4]))
        _ = dir
    }

    @Test func keyboardMovement() throws {
        let (model, ids, dir) = try makeModel()
        model.move(by: 1, extend: false)
        #expect(model.selection == [ids[1]])
        model.move(by: 1, extend: true)
        model.move(by: 1, extend: true)
        #expect(model.selection == Set(ids[1...3]))
        #expect(model.cursor == ids[3])
        model.move(by: -3, extend: true)
        #expect(model.selection == Set(ids[0...1]))
        model.move(by: -1, extend: false)
        #expect(model.selection == [ids[0]])
        model.move(by: 10, extend: false)
        #expect(model.selection == [ids[4]])
        model.selectFirst()
        #expect(model.selection == [ids[0]])
        model.selectLast()
        #expect(model.selection == [ids[4]])
        model.selectAll()
        #expect(model.selection == Set(ids))
        #expect(model.selectedItems.map(\.text) == ["e", "d", "c", "b", "a"])
        _ = dir
    }

    @Test func selectionSurvivesDeletes() throws {
        let (model, ids, dir) = try makeModel()
        model.click(ids[2], mode: .single)
        model.performDelete([ids[2]])
        model.reload()
        #expect(!model.ids.contains(ids[2]))
        #expect(model.selection == [ids[3]])
        model.undoDelete()
        model.reload()
        #expect(model.ids.contains(ids[2]))
        _ = dir
    }

    @Test func pasteAsksForAccessibilityFirst() throws {
        let (model, ids, dir) = try makeModel()
        model.context.preferences.pasteMode = .activeApp
        model.paste([ids[0]], plainText: false)
        guard case .accessibility(_, let promptIDs, let plain) = model.prompt else {
            Issue.record("Kein Bedienungshilfen-Hinweis")
            return
        }
        #expect(promptIDs == [ids[0]])
        #expect(!plain)
        model.resolveAccessibilityPrompt(.neverAsk)
        #expect(model.prompt == nil)
        #expect(model.context.preferences.accessibilityPromptSuppressed)
        // Suppressed: no prompt any more.
        model.paste([ids[0]], plainText: true)
        #expect(model.prompt == nil)
        _ = dir
    }

    @Test func alwaysPlainTextAppliesToPrompt() throws {
        let (model, ids, dir) = try makeModel()
        model.context.preferences.pasteMode = .activeApp
        model.context.preferences.alwaysPlainText = true
        model.paste([ids[0]], plainText: false)
        guard case .accessibility(_, _, let plain) = model.prompt else {
            Issue.record("Kein Bedienungshilfen-Hinweis")
            return
        }
        #expect(plain)
        _ = dir
    }

    @Test func listsAndReveal() throws {
        let (model, ids, dir) = try makeModel()
        let board = try model.context.store.createPinboard(name: "Arbeit", color: .blue)
        try model.context.store.pin([ids[1], ids[3]], to: board.id)
        model.show(list: .pinboard(board.id))
        #expect(model.list == .pinboard(board.id))
        #expect(Set(model.ids) == [ids[1], ids[3]])
        model.reveal(ids[3], in: .history)
        #expect(model.list == .history)
        #expect(model.selection == [ids[3]])
        #expect(model.scrollTarget?.placement == .center)
        _ = dir
    }

    @Test func escapeOrder() throws {
        let (model, ids, dir) = try makeModel()
        model.edit.beginRename(try #require(model.item(ids[0])))
        #expect(model.edit.renamingItemID == ids[0])
        #expect(model.perform(.escape))
        #expect(model.edit.renamingItemID == nil)
        model.search.beginTyping("b")
        #expect(model.search.isActive)
        #expect(model.perform(.escape))
        _ = dir
    }
}
