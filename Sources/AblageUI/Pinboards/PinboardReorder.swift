import AblageCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A pinboard tab being dragged sideways. Live: the tab follows the pointer, the others make room.
public struct TabDrag: Equatable, Sendable {
    public var id: PinboardID
    public var translation: CGFloat
}

/// Where cards dropped on a card of a pinboard land: before or after it.
public struct CardInsertion: Equatable, Sendable {
    public var itemID: ItemID
    public var after: Bool
}

/// Geometry of reordering tabs by drag (pure, unit-tested).
enum TabReorder {
    /// Index the dragged tab moves to: the number of other tabs whose centre lies left of its centre.
    static func targetIndex(widths: [CGFloat], spacing: CGFloat, dragged: Int, translation: CGFloat) -> Int {
        guard widths.indices.contains(dragged) else { return dragged }
        let centers = self.centers(widths: widths, spacing: spacing)
        let moved = centers[dragged] + translation
        return centers.indices.filter { $0 != dragged && centers[$0] < moved }.count
    }

    /// Horizontal offset of tab `index` while `dragged` is moved by `translation`.
    static func offset(of index: Int, widths: [CGFloat], spacing: CGFloat, dragged: Int, translation: CGFloat) -> CGFloat {
        guard widths.indices.contains(dragged), widths.indices.contains(index) else { return 0 }
        if index == dragged { return translation }
        let target = targetIndex(widths: widths, spacing: spacing, dragged: dragged, translation: translation)
        let room = widths[dragged] + spacing
        if dragged < index, index <= target { return -room }
        if target <= index, index < dragged { return room }
        return 0
    }

    static func centers(widths: [CGFloat], spacing: CGFloat) -> [CGFloat] {
        var x: CGFloat = 0
        return widths.map { width in
            defer { x += width + spacing }
            return x + width / 2
        }
    }
}

extension PinboardController {
    /// Gap between tabs (`PinboardTabsView`).
    static let tabSpacing: CGFloat = 4

    func beginTabDrag(_ id: PinboardID) {
        guard renamingID == nil, !isModal else { return }
        tabDrag = TabDrag(id: id, translation: 0)
    }

    func updateTabDrag(_ translation: CGFloat) {
        guard tabDrag != nil else { return }
        tabDrag?.translation = translation
    }

    /// Ends the drag and stores the new tab order.
    func endTabDrag() {
        guard let drag = tabDrag else { return }
        tabDrag = nil
        let ids = store.pinboards.map(\.id)
        guard let from = ids.firstIndex(of: drag.id) else { return }
        let target = TabReorder.targetIndex(
            widths: ids.map { tabWidths[$0] ?? 0 }, spacing: Self.tabSpacing, dragged: from, translation: drag.translation
        )
        guard target != from else { return }
        do { try store.movePinboard(drag.id, to: target) } catch { beep() }
    }

    /// Live offset of a pinboard tab during a tab drag.
    func tabOffset(_ id: PinboardID) -> CGFloat {
        guard let drag = tabDrag else { return 0 }
        let ids = store.pinboards.map(\.id)
        guard let dragged = ids.firstIndex(of: drag.id), let index = ids.firstIndex(of: id) else { return 0 }
        return TabReorder.offset(
            of: index, widths: ids.map { tabWidths[$0] ?? 0 }, spacing: Self.tabSpacing,
            dragged: dragged, translation: drag.translation
        )
    }

    // MARK: Reordering cards

    /// Cards can be reordered when a pinboard is shown (not search results).
    var reorderablePinboard: PinboardID? {
        guard let panel, !panel.showsSearchResults else { return nil }
        return panel.list.pinboardID
    }

    /// Moves dropped cards before or after `target` in the shown pinboard. Returns false when nothing moved.
    @discardableResult
    func moveItems(_ ids: [ItemID], onto target: ItemID, after: Bool) -> Bool {
        insertion = nil
        guard let board = reorderablePinboard else { return false }
        let current = store.itemIDs(in: .pinboard(board))
        let moving = ids.filter(current.contains)
        guard !moving.isEmpty, let index = current.firstIndex(of: target) else { return false }
        if moving == [target] { return false }
        do {
            try store.moveItems(moving, in: board, to: after ? index + 1 : index)
            return true
        } catch {
            beep()
            return false
        }
    }
}

/// Reads the dragged item ids from the drag pasteboard (cards started the drag in this app).
enum PinboardDrop {
    static let pasteboardType = NSPasteboard.PasteboardType(UTType.ablageItemIDs.identifier)

    @MainActor
    static func ids(from pasteboard: NSPasteboard) -> [ItemID] {
        guard let data = pasteboard.data(forType: pasteboardType) else { return [] }
        return DragPasteboard.itemIDs(from: data)
    }
}

/// Drop target on each card for reordering inside a pinboard, with an insertion line on the side
/// where the cards will land.
struct PinboardReorderDropModifier: ViewModifier {
    var controller: PinboardController
    var list: ItemList
    var itemID: ItemID
    @ViewState private var width: CGFloat = 0

    func body(content: Content) -> some View {
        if list.pinboardID != nil, controller.reorderablePinboard == list.pinboardID {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .overlay {
                    if let insertion = controller.insertion, insertion.itemID == itemID {
                        InsertionLine()
                            .frame(maxWidth: .infinity, alignment: insertion.after ? .trailing : .leading)
                            .offset(x: insertion.after ? 10 : -10)
                            .allowsHitTesting(false)
                    }
                }
                .onDrop(of: [.ablageItemIDs], delegate: CardReorderDropDelegate(
                    controller: controller, itemID: itemID, width: width
                ))
        } else {
            content
        }
    }
}

/// The accent-coloured line between cards while dragging.
struct InsertionLine: View {
    var body: some View {
        Capsule()
            .fill(Color.accentColor)
            .frame(width: 4)
            .padding(.vertical, 6)
            .shadow(color: .black.opacity(0.2), radius: 1)
    }
}

@MainActor
struct CardReorderDropDelegate: DropDelegate {
    var controller: PinboardController
    var itemID: ItemID
    var width: CGFloat

    func validateDrop(info: DropInfo) -> Bool {
        controller.reorderablePinboard != nil && info.hasItemsConforming(to: [.ablageItemIDs])
    }

    func dropEntered(info: DropInfo) {
        update(info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if controller.insertion?.itemID == itemID { controller.insertion = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        let after = isAfter(info)
        let ids = PinboardDrop.ids(from: NSPasteboard(name: .drag))
        return controller.moveItems(ids, onto: itemID, after: after)
    }

    private func update(_ info: DropInfo) {
        let insertion = CardInsertion(itemID: itemID, after: isAfter(info))
        if controller.insertion != insertion { controller.insertion = insertion }
    }

    private func isAfter(_ info: DropInfo) -> Bool {
        width > 0 && info.location.x > width / 2
    }
}
