import AppKit
import Testing
@testable import AblageCore
@testable import AblageUI

/// In search results the context menu shows ⌘G next to the entry that ⌘G actually opens
/// (`PanelModel.homeList`: the current list, else the history, else the pinboard).
@Suite("Kontextmenü: ⌘G")
@MainActor
struct CardMenuRevealTests {
    private func snapshot(_ text: String) -> PasteboardSnapshot {
        PasteboardSnapshot(items: [.init(representations: [.init(type: PasteboardTypes.utf8PlainText, data: Data(text.utf8))])])
    }

    /// Where the menu entries that carry ⌘G lead: "Verlauf" for "Im Verlauf zeigen", "Pinboard" for
    /// "In <Pinboard> zeigen" (independent of how the pinboard name is quoted).
    private func commandG(_ model: PanelModel, _ id: ItemID) -> [String] {
        CardMenuBuilder(model: model).menu(for: [id]).items.filter { $0.keyEquivalent == "g" }.map { item in
            item.title == "Im Verlauf zeigen" ? "Verlauf" : item.title.contains("Arbeit") ? "Pinboard" : item.title
        }
    }

    private func search(_ model: PanelModel, from list: ItemList, for text: String) {
        model.prepareForShow(list: list)
        model.search.activate()
        model.search.text = text
    }

    @Test func hintFollowsTheListCommandGOpens() async throws {
        let (context, dir) = try makeContext()
        let store = context.store
        let board = try store.createPinboard(name: "Arbeit", color: .blue)
        let both = try await store.insert(snapshot("Angebot Wartung")).item
        try store.pin([both.id], to: board.id)
        let pinnedOnly = try await store.insert(snapshot("Angebot Kantine"), options: InsertOptions(inHistory: false, pinboardID: board.id)).item
        let historyOnly = try await store.insert(snapshot("Angebot Druckerei")).item
        let model = PanelModel(context: context)

        // Searching from the pinboard: ⌘G stays in that pinboard for items that live there.
        search(model, from: .pinboard(board.id), for: "angebot")
        #expect(model.showsSearchResults)
        #expect(commandG(model, both.id) == ["Pinboard"])
        #expect(commandG(model, pinnedOnly.id) == ["Pinboard"])
        #expect(commandG(model, historyOnly.id) == ["Verlauf"])

        // Searching from the history: the history first, the pinboard for pinned-only items.
        search(model, from: .history, for: "angebot")
        #expect(commandG(model, both.id) == ["Verlauf"])
        #expect(commandG(model, pinnedOnly.id) == ["Pinboard"])

        // The hint and ⌘G agree.
        for id in [both.id, pinnedOnly.id, historyOnly.id] {
            let item = try #require(store.item(id))
            let title = commandG(model, id).first
            let home = model.homeList(of: item)
            #expect(title == (home == .history ? "Verlauf" : "Pinboard"))
        }
        _ = dir
    }
}
