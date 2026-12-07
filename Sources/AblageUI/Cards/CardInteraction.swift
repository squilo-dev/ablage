import AblageCore
import AppKit
import SwiftUI

/// Mouse handling on a card in AppKit: click / ⌘-click / ⇧-click selection, double-click paste,
/// click on the title of the selected card to rename, context menu, dragging cards out.
struct CardInteraction: NSViewRepresentable {
    var itemID: ItemID
    var model: PanelModel
    /// Title area in card coordinates (top-left origin).
    var titleFrame: CGRect

    func makeNSView(context: Context) -> CardInteractionView {
        let view = CardInteractionView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: CardInteractionView, context: Context) {
        view.itemID = itemID
        view.model = model
        view.titleFrame = titleFrame
    }
}

final class CardInteractionView: NSView, NSDraggingSource {
    var itemID: ItemID?
    weak var model: PanelModel?
    var titleFrame: CGRect = .zero

    private var mouseDownEvent: NSEvent?
    private var wasOnlySelectionOnMouseDown = false
    private var didStartDrag = false

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let id = itemID, let model else { return }
        if event.modifierFlags.contains(.control) {
            showContextMenu(event)
            return
        }
        mouseDownEvent = event
        didStartDrag = false
        wasOnlySelectionOnMouseDown = model.selection == [id]
        model.search.leaveField()
        let flags = event.modifierFlags

        if event.clickCount >= 2 {
            let ids = model.selection.contains(id) && model.selection.count > 1 ? model.orderedSelection : [id]
            if ids == [id] { model.click(id, mode: .single) }
            model.paste(ids, plainText: flags.contains(.shift))
        } else if flags.contains(.command) {
            model.click(id, mode: .toggle)
        } else if flags.contains(.shift) {
            model.click(id, mode: .range)
        } else if !model.selection.contains(id) {
            model.click(id, mode: .single)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let down = mouseDownEvent else { return }
        let start = down.locationInWindow
        let now = event.locationInWindow
        guard hypot(now.x - start.x, now.y - start.y) > 4 else { return }
        didStartDrag = true
        startDrag(with: down)
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownEvent = nil }
        guard !didStartDrag, mouseDownEvent != nil, event.clickCount == 1,
              let id = itemID, let model else { return }
        let flags = event.modifierFlags
        guard !flags.contains(.command), !flags.contains(.shift) else { return }
        let point = convert(event.locationInWindow, from: nil)
        if wasOnlySelectionOnMouseDown, titleFrame.contains(point), let item = model.item(id) {
            model.edit.beginRename(item)
            return
        }
        model.click(id, mode: .single)
    }

    override func rightMouseDown(with event: NSEvent) {
        showContextMenu(event)
    }

    private func showContextMenu(_ event: NSEvent) {
        guard let id = itemID, let model else { return }
        if !model.selection.contains(id) { model.click(id, mode: .single) }
        let menu = CardMenuBuilder(model: model).menu(for: model.orderedSelection)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    // MARK: Dragging out

    private func startDrag(with event: NSEvent) {
        guard let id = itemID, let model else { return }
        let ids = model.selection.contains(id) ? model.orderedSelection : [id]
        if !model.selection.contains(id) { model.click(id, mode: .single) }
        let writers = DragPasteboard.items(for: ids, store: model.context.store)
        guard !writers.isEmpty else { return }
        let image = cardImage()
        let items: [NSDraggingItem] = writers.enumerated().map { index, writer in
            let item = NSDraggingItem(pasteboardWriter: writer)
            let frame = bounds.offsetBy(dx: CGFloat(min(index, 4)) * 6, dy: CGFloat(min(index, 4)) * 6)
            item.setDraggingFrame(frame, contents: index == 0 ? image : nil)
            return item
        }
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .pile
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.copy, .move, .generic] : [.copy, .generic]
    }

    /// The card as it is drawn in the window (for the drag image).
    private func cardImage() -> NSImage {
        let image = NSImage(size: bounds.size)
        guard let content = window?.contentView else { return image }
        let rect = convert(bounds, to: content)
        guard let rep = content.bitmapImageRepForCachingDisplay(in: rect) else { return image }
        content.cacheDisplay(in: rect, to: rep)
        image.addRepresentation(rep)
        return image
    }
}
