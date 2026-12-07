import AblageCore
import AppKit
import SwiftUI

/// Mouse handling on a tab in AppKit: click selects at once (no wait for a double-click), double-click renames,
/// dragging sideways reorders pinboard tabs, right-click or ctrl-click opens the tab menu, and cards dragged
/// onto a pinboard tab are pinned there.
struct PinboardTabInteraction: NSViewRepresentable {
    var list: ItemList
    var controller: PinboardController

    func makeNSView(context: Context) -> PinboardTabInteractionView {
        let view = PinboardTabInteractionView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: PinboardTabInteractionView, context: Context) {
        view.list = list
        view.controller = controller
    }
}

final class PinboardTabInteractionView: NSView {
    var list: ItemList = .history
    weak var controller: PinboardController?

    private var mouseDownEvent: NSEvent?
    private var isDraggingTab = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([PinboardDrop.pasteboardType])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        guard let controller else { return }
        if event.modifierFlags.contains(.control) {
            showMenu(event)
            return
        }
        isDraggingTab = false
        mouseDownEvent = event
        if event.clickCount >= 2 {
            mouseDownEvent = nil
            if let id = list.pinboardID { controller.beginRename(id) }
            return
        }
        controller.select(list)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let controller, let id = list.pinboardID, let down = mouseDownEvent else { return }
        let translation = event.locationInWindow.x - down.locationInWindow.x
        if !isDraggingTab {
            guard abs(translation) > 4 else { return }
            isDraggingTab = true
            controller.beginTabDrag(id)
        }
        controller.updateTabDrag(translation)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownEvent = nil
            isDraggingTab = false
        }
        if isDraggingTab { controller?.endTabDrag() }
    }

    override func rightMouseDown(with event: NSEvent) {
        showMenu(event)
    }

    private func showMenu(_ event: NSEvent) {
        guard let controller, let menu = controller.tabMenu(for: list) else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    // MARK: Dropping cards

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateDropTarget(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateDropTarget(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        clearDropTarget()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        clearDropTarget()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let controller, list.pinboardID != nil else { return false }
        return controller.handleDrop(PinboardDrop.ids(from: sender.draggingPasteboard), on: list)
    }

    private func updateDropTarget(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let controller, list.pinboardID != nil,
              sender.draggingPasteboard.availableType(from: [PinboardDrop.pasteboardType]) != nil else { return [] }
        if controller.dropTarget != list { controller.dropTarget = list }
        return .generic
    }

    private func clearDropTarget() {
        if let controller, controller.dropTarget == list { controller.dropTarget = nil }
    }
}
