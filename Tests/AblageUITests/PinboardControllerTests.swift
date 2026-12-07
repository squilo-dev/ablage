import AppKit
import Testing
@testable import AblageCore
@testable import AblageUI

@Suite("Pinboards")
@MainActor
struct PinboardControllerTests {
    /// Five items; `ids` in display order (newest first): e, d, c, b, a. Panel open on Verlauf.
    private func makeModel() throws -> (PanelModel, [ItemID], TempDir) {
        let (context, dir) = try makeContext()
        let inserted = try insertTexts(["a", "b", "c", "d", "e"], into: context.store)
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        return (model, Array(inserted.reversed()), dir)
    }

    // MARK: Sheet "Neues Pinboard"

    @Test func newPinboardSheetCreatesAndShowsPinboard() throws {
        let (model, _, dir) = try makeModel()
        let controller = model.pinboards
        model.perform(.newPinboard)
        let draft = try #require(controller.draft)
        #expect(draft.title == "Neues Pinboard")
        #expect(draft.confirmTitle == "Erstellen")
        #expect(draft.color == PinboardColor.suggested(forIndex: 0))
        #expect(!draft.canCommit)

        // Blank name: nothing is created, the sheet stays open.
        controller.draft?.name = "   "
        controller.commitDraft()
        #expect(controller.draft != nil)
        #expect(model.context.store.pinboards.isEmpty)

        controller.draft?.name = "  Reise  "
        controller.draft?.color = .purple
        controller.commitDraft()
        #expect(controller.draft == nil)
        let board = try #require(model.context.store.pinboards.first)
        #expect(board.name == "Reise")
        #expect(board.color == .purple)
        #expect(model.list == .pinboard(board.id))
        _ = dir
    }

    @Test func newPinboardFromPinMenuPinsSelection() throws {
        let (model, ids, dir) = try makeModel()
        let store = model.context.store
        model.pinboards.beginNewPinboard(pinning: [ids[1], ids[3]])
        model.pinboards.draft?.name = "Arbeit"
        model.perform(.paste(plainText: false))   // Return
        let board = try #require(store.pinboards.first)
        #expect(Set(store.itemIDs(in: .pinboard(board.id))) == [ids[1], ids[3]])
        #expect(store.item(ids[1])?.inHistory == true)
        // Stays on the list the items were pinned from.
        #expect(model.list == .history)
        _ = dir
    }

    @Test func namesAreTrimmedAndLimited() {
        #expect(PinboardController.validName("  Uni ") == "Uni")
        #expect(PinboardController.validName(" \n ") == nil)
        let long = String(repeating: "x", count: 60)
        #expect(PinboardController.validName(long)?.count == PinboardController.maximumNameLength)
    }

    // MARK: Edit, rename, delete

    @Test func editSheetUpdatesNameAndColour() throws {
        let (model, _, dir) = try makeModel()
        let store = model.context.store
        let board = try store.createPinboard(name: "Arbeit", color: .blue)
        model.pinboards.beginEdit(board.id)
        let draft = try #require(model.pinboards.draft)
        #expect(draft.title == "Pinboard bearbeiten")
        #expect(draft.confirmTitle == "Sichern")
        #expect(draft.name == "Arbeit")
        #expect(draft.color == .blue)
        model.pinboards.draft?.name = "Projekt"
        model.pinboards.draft?.color = .green
        model.pinboards.commitDraft()
        #expect(store.pinboard(board.id)?.name == "Projekt")
        #expect(store.pinboard(board.id)?.color == .green)
        _ = dir
    }

    @Test func inlineRename() throws {
        let (model, _, dir) = try makeModel()
        let store = model.context.store
        let board = try store.createPinboard(name: "Uni", color: .green)
        let controller = model.pinboards
        controller.beginRename(board.id)
        #expect(controller.renamingID == board.id)
        #expect(controller.capturesTextInput)
        controller.commitRename(board.id, name: "  Studium ")
        #expect(store.pinboard(board.id)?.name == "Studium")
        #expect(controller.renamingID == nil)

        // Blank keeps the old name; Esc cancels.
        controller.beginRename(board.id)
        controller.commitRename(board.id, name: "  ")
        #expect(store.pinboard(board.id)?.name == "Studium")
        controller.beginRename(board.id)
        #expect(model.perform(.escape))
        #expect(controller.renamingID == nil)
        #expect(model.isVisible)
        _ = dir
    }

    @Test func deleteAsksThenDeletesAndShowsHistory() throws {
        let (model, ids, dir) = try makeModel()
        let store = model.context.store
        let arbeit = try store.createPinboard(name: "Arbeit", color: .blue)
        let uni = try store.createPinboard(name: "Uni", color: .green)
        try store.pin([ids[0]], to: uni.id)
        let pinnedOnly = try #require(try insertTexts(["nur angeheftet"], into: store).first)
        try store.pin([pinnedOnly], to: uni.id)
        try store.delete([pinnedOnly], from: .history)   // now only on the pinboard
        #expect(store.item(pinnedOnly)?.inHistory == false)

        model.show(list: .pinboard(uni.id))
        model.pinboards.requestDelete(uni.id)
        let question = try #require(model.pinboards.deletionQuestion)
        #expect(question.title == "„Uni“ löschen?")
        #expect(question.message
            == "Das Pinboard und alle Inhalte werden gelöscht. Das kann nicht rückgängig gemacht werden.")
        #expect(model.pinboards.isModal)

        // Esc cancels, Return confirms.
        model.perform(.escape)
        #expect(store.pinboard(uni.id) != nil)
        model.pinboards.requestDelete(uni.id)
        model.perform(.paste(plainText: false))
        #expect(store.pinboard(uni.id) == nil)
        #expect(store.item(pinnedOnly) == nil)
        #expect(store.item(ids[0])?.inHistory == true)
        #expect(model.list == .history, "like Paste: the open pinboard is gone, Verlauf opens")

        // Deleting a pinboard that is not shown keeps the list.
        model.show(list: .pinboard(arbeit.id))
        let privat = try store.createPinboard(name: "Privat", color: .orange)
        model.pinboards.requestDelete(privat.id)
        model.pinboards.confirmDelete()
        #expect(model.list == .pinboard(arbeit.id))
        _ = dir
    }

    // MARK: Keys while a sheet is open

    @Test func sheetTakesKeysAndPanelHideDismissesIt() throws {
        let (model, ids, dir) = try makeModel()
        model.perform(.newPinboard)
        #expect(model.pinboards.isModal)
        model.perform(.move(1))
        model.perform(.delete)
        #expect(model.selection == [ids[0]])
        #expect(model.prompt == nil)
        #expect(model.perform(.escape))
        #expect(model.pinboards.draft == nil)
        #expect(model.isVisible)

        model.perform(.newPinboard)
        model.didHide()
        #expect(model.pinboards.draft == nil)
        // Nothing open: keys go to the panel.
        #expect(!model.pinboards.intercept(.move(1)))
        _ = dir
    }

    // MARK: Lists

    @Test func nextAndPreviousListDoNotWrap() throws {
        let (model, _, dir) = try makeModel()
        let store = model.context.store
        let a = try store.createPinboard(name: "A", color: .red)
        let b = try store.createPinboard(name: "B", color: .blue)
        #expect(model.pinboards.lists == [.history, .pinboard(a.id), .pinboard(b.id)])
        model.perform(.nextList)
        #expect(model.list == .pinboard(a.id))
        model.perform(.nextList)
        model.perform(.nextList)
        #expect(model.list == .pinboard(b.id))
        model.perform(.previousList)
        model.perform(.previousList)
        model.perform(.previousList)
        #expect(model.list == .history)
        _ = dir
    }

    @Test func reopensOnHistoryAfterCopyOtherwiseLastList() throws {
        let (model, ids, dir) = try makeModel()
        let board = try model.context.store.createPinboard(name: "Arbeit", color: .blue)
        model.show(list: .pinboard(board.id))
        model.didHide()
        model.prepareForShow()
        #expect(model.list == .pinboard(board.id))
        #expect(model.context.preferences.lastList == .pinboard(board.id))

        model.didHide()
        let item = try #require(model.context.store.item(ids[2]))
        model.didCapture(.bumped(item))
        model.prepareForShow()
        #expect(model.list == .history)
        _ = dir
    }

    // MARK: Pinning, drops, reordering

    @Test func pinUnpinAndDrops() throws {
        let (model, ids, dir) = try makeModel()
        let store = model.context.store
        let board = try store.createPinboard(name: "Arbeit", color: .blue)
        #expect(!model.pinboards.handleDrop([ids[0]], on: .history))
        #expect(model.pinboards.handleDrop([ids[0], ids[1]], on: .pinboard(board.id)))
        #expect(store.itemIDs(in: .pinboard(board.id)) == [ids[0], ids[1]])
        model.pinboards.unpin([ids[0], ids[1]])
        #expect(store.itemIDs(in: .pinboard(board.id)).isEmpty)
        #expect(store.item(ids[0])?.inHistory == true)
        _ = dir
    }

    @Test func reorderCardsInsidePinboard() throws {
        let (model, ids, dir) = try makeModel()
        let store = model.context.store
        let board = try store.createPinboard(name: "Arbeit", color: .blue)
        try store.pin([ids[0], ids[1], ids[2], ids[3]], to: board.id)
        let controller = model.pinboards

        // Not in the history list.
        #expect(!controller.moveItems([ids[0]], onto: ids[2], after: true))

        model.show(list: .pinboard(board.id))
        #expect(controller.moveItems([ids[0]], onto: ids[2], after: true))
        #expect(store.itemIDs(in: .pinboard(board.id)) == [ids[1], ids[2], ids[0], ids[3]])
        #expect(controller.moveItems([ids[3], ids[2]], onto: ids[1], after: false))
        #expect(store.itemIDs(in: .pinboard(board.id)) == [ids[2], ids[3], ids[1], ids[0]])
        // Dropping a card on itself or items from elsewhere changes nothing.
        #expect(!controller.moveItems([ids[1]], onto: ids[1], after: true))
        #expect(!controller.moveItems([ids[4]], onto: ids[1], after: true))
        _ = dir
    }

    @Test func tabReorderGeometry() {
        let widths: [CGFloat] = [60, 40, 80]
        // Centres: 30, 82, 146.
        #expect(TabReorder.targetIndex(widths: widths, spacing: 4, dragged: 0, translation: 0) == 0)
        #expect(TabReorder.targetIndex(widths: widths, spacing: 4, dragged: 0, translation: 40) == 0)
        #expect(TabReorder.targetIndex(widths: widths, spacing: 4, dragged: 0, translation: 60) == 1)
        #expect(TabReorder.targetIndex(widths: widths, spacing: 4, dragged: 0, translation: 200) == 2)
        #expect(TabReorder.targetIndex(widths: widths, spacing: 4, dragged: 2, translation: -100) == 1)
        #expect(TabReorder.targetIndex(widths: widths, spacing: 4, dragged: 2, translation: -150) == 0)

        #expect(TabReorder.offset(of: 1, widths: widths, spacing: 4, dragged: 0, translation: 60) == -64)
        #expect(TabReorder.offset(of: 2, widths: widths, spacing: 4, dragged: 0, translation: 60) == 0)
        #expect(TabReorder.offset(of: 0, widths: widths, spacing: 4, dragged: 0, translation: 60) == 60)
        #expect(TabReorder.offset(of: 1, widths: widths, spacing: 4, dragged: 2, translation: -100) == 84)
        #expect(TabReorder.offset(of: 0, widths: widths, spacing: 4, dragged: 2, translation: -100) == 0)
    }

    @Test func tabDragStoresNewOrder() throws {
        let (model, _, dir) = try makeModel()
        let store = model.context.store
        let a = try store.createPinboard(name: "A", color: .red)
        let b = try store.createPinboard(name: "B", color: .blue)
        let c = try store.createPinboard(name: "C", color: .green)
        let controller = model.pinboards
        controller.tabWidths = [a.id: 60, b.id: 40, c.id: 80]
        controller.beginTabDrag(a.id)
        controller.updateTabDrag(200)
        #expect(controller.tabOffset(b.id) == -64)
        controller.endTabDrag()
        #expect(controller.tabDrag == nil)
        #expect(store.pinboards.map(\.id) == [b.id, c.id, a.id])
        _ = dir
    }

    // MARK: Menus

    @Test func pinMenuListsPinboardsAndNewPinboard() throws {
        let (model, ids, dir) = try makeModel()
        let store = model.context.store
        let arbeit = try store.createPinboard(name: "Arbeit", color: .blue)
        _ = try store.createPinboard(name: "Uni", color: .green)
        try store.pin([ids[0]], to: arbeit.id)

        let single = model.pinboards.pinMenu(for: [ids[0]])
        // NSMenuItem stores the no-break space before "…" as a normal space.
        #expect(single.items.map(\.title) == ["Arbeit", "Uni", "", "Neues Pinboard …"])
        #expect(single.items[0].state == .on)
        #expect(single.items[1].state == .off)
        // Mixed selection: no checkmark.
        let mixed = model.pinboards.pinMenu(for: [ids[0], ids[1]])
        #expect(mixed.items[0].state == .off)

        // Choosing a pinboard pins all selected items.
        let uniEntry = try #require(mixed.items[1] as? ActionMenuItem)
        _ = uniEntry.target?.perform(uniEntry.action, with: uniEntry)
        #expect(Set(store.itemIDs(in: .pinboard(store.pinboards[1].id))) == [ids[0], ids[1]])

        let (emptyContext, emptyDir) = try makeContext()
        let empty = PanelModel(context: emptyContext).pinboards.pinMenu(for: [ids[0]])
        #expect(empty.items.map(\.title) == ["Neues Pinboard …"])
        _ = (dir, emptyDir)
    }

    @Test func tabMenus() throws {
        let (model, _, dir) = try makeModel()
        let board = try model.context.store.createPinboard(name: "Arbeit", color: .blue)
        let menu = try #require(model.pinboards.tabMenu(for: .pinboard(board.id)))
        #expect(menu.items.map(\.title) == ["Umbenennen", "Bearbeiten …", "", "Löschen …"])
        let history = try #require(model.pinboards.tabMenu(for: .history))
        #expect(history.items.map(\.title) == ["Neues Pinboard …"])
        _ = dir
    }

    @Test func cardMenuOffersPinAndUnpin() throws {
        let (model, ids, dir) = try makeModel()
        let store = model.context.store
        let board = try store.createPinboard(name: "Arbeit", color: .blue)
        let titles = { (ids: [ItemID]) in CardMenuBuilder(model: model).menu(for: ids).items.map(\.title) }
        #expect(titles([ids[0], ids[1]]).contains("Anheften an"))
        #expect(!titles([ids[0], ids[1]]).contains("Vom Pinboard lösen"))
        try store.pin([ids[1]], to: board.id)
        let pinned = titles([ids[0], ids[1]])
        #expect(pinned.contains("Vom Pinboard lösen"))
        #expect(!pinned.contains("Lösen"), "too close to Löschen")
        // Löschen comes last, after a separator.
        #expect(pinned.last == "Löschen")
        #expect(pinned.dropLast().last == "")

        // Search results name the pinboard in quotes.
        model.search.beginTyping("d")
        let found = titles([ids[1]])
        #expect(found.contains("Im Verlauf zeigen"))
        #expect(found.contains("In „Arbeit“ zeigen"))
        _ = dir
    }

    /// Every pair of palette colours stays clearly apart in light and dark mode (CIEDE2000 at least 22; red and
    /// orange, the closest pair of system colours, are about 25). System pink and system red are about 7 apart.
    @Test func paletteColoursAreDistinct() {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            var colours: [(PinboardColor, ColourDifference.Lab)] = []
            var systemPinkToRed = 0.0
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                colours = PinboardColor.allCases.map { ($0, ColourDifference.lab($0.nsColor)) }
                systemPinkToRed = ColourDifference.ciede2000(ColourDifference.lab(.systemPink), ColourDifference.lab(.systemRed))
            }
            #expect(systemPinkToRed < 22, "the reason for the own pink")
            for (i, a) in colours.enumerated() {
                for b in colours[(i + 1)...] {
                    let distance = ColourDifference.ciede2000(a.1, b.1)
                    #expect(distance >= 22, "\(a.0) and \(b.0) in \(name.rawValue): ΔE00 \(Int(distance))")
                }
            }
        }
    }

    @Test func sceneNamesBelongToPinboards() {
        let scenes = SnapshotRegistry.pinboardsScenes
        #expect(scenes.count >= 5)
        #expect(scenes.allSatisfy { $0.owner == "pinboards" && $0.name.hasPrefix("pinboards-") })
    }
}

/// CIE Lab and the CIEDE2000 colour difference (sRGB, D65), for the palette test.
enum ColourDifference {
    typealias Lab = (l: Double, a: Double, b: Double)

    static func lab(_ color: NSColor) -> Lab {
        let c = color.usingColorSpace(.sRGB)!
        return lab(red: Double(c.redComponent), green: Double(c.greenComponent), blue: Double(c.blueComponent))
    }

    static func lab(red: Double, green: Double, blue: Double) -> Lab {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let r = linear(red), g = linear(green), b = linear(blue)
        let x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16 / 116 }
        return (116 * f(y) - 16, 500 * (f(x) - f(y)), 200 * (f(y) - f(z)))
    }

    static func ciede2000(_ x: Lab, _ y: Lab) -> Double {
        func rad(_ degrees: Double) -> Double { degrees * .pi / 180 }
        func hue(_ b: Double, _ a: Double) -> Double {
            let h = atan2(b, a) * 180 / .pi
            return h < 0 ? h + 360 : h
        }
        let meanC = (hypot(x.a, x.b) + hypot(y.a, y.b)) / 2
        let g = 0.5 * (1 - sqrt(pow(meanC, 7) / (pow(meanC, 7) + pow(25, 7))))
        let a1 = (1 + g) * x.a, a2 = (1 + g) * y.a
        let c1 = hypot(a1, x.b), c2 = hypot(a2, y.b)
        let h1 = hue(x.b, a1), h2 = hue(y.b, a2)
        var dh = h2 - h1
        if c1 * c2 == 0 { dh = 0 } else if dh > 180 { dh -= 360 } else if dh < -180 { dh += 360 }
        let dL = y.l - x.l, dC = c2 - c1
        let dH = 2 * sqrt(c1 * c2) * sin(rad(dh / 2))
        let meanL = (x.l + y.l) / 2, meanCp = (c1 + c2) / 2
        let meanH: Double
        if c1 * c2 == 0 { meanH = h1 + h2 }
        else if abs(h1 - h2) <= 180 { meanH = (h1 + h2) / 2 }
        else { meanH = h1 + h2 < 360 ? (h1 + h2 + 360) / 2 : (h1 + h2 - 360) / 2 }
        let t = 1 - 0.17 * cos(rad(meanH - 30)) + 0.24 * cos(rad(2 * meanH)) + 0.32 * cos(rad(3 * meanH + 6))
            - 0.2 * cos(rad(4 * meanH - 63))
        let theta = 30 * exp(-pow((meanH - 275) / 25, 2))
        let rc = 2 * sqrt(pow(meanCp, 7) / (pow(meanCp, 7) + pow(25, 7)))
        let sl = 1 + 0.015 * pow(meanL - 50, 2) / sqrt(20 + pow(meanL - 50, 2))
        let sc = 1 + 0.045 * meanCp, sh = 1 + 0.015 * meanCp * t
        let rt = -sin(rad(2 * theta)) * rc
        return sqrt(pow(dL / sl, 2) + pow(dC / sc, 2) + pow(dH / sh, 2) + rt * (dC / sc) * (dH / sh))
    }
}
