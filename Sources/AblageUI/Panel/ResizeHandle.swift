import AppKit
import SwiftUI

/// Invisible strip along the top edge: drag to change the panel height (SPEC §5).
struct ResizeHandle: NSViewRepresentable {
    var model: PanelModel

    func makeNSView(context: Context) -> ResizeHandleView {
        let view = ResizeHandleView()
        view.model = model
        return view
    }

    func updateNSView(_ view: ResizeHandleView, context: Context) {
        view.model = model
    }
}

final class ResizeHandleView: NSView {
    weak var model: PanelModel?
    private var startMouseY: CGFloat = 0
    private var startHeight: CGFloat = 0
    private var lastHeight: CGFloat = 0

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .frameResize(position: .top, directions: .all))
    }

    override func mouseDown(with event: NSEvent) {
        startMouseY = NSEvent.mouseLocation.y
        startHeight = window?.frame.height ?? 0
        lastHeight = startHeight
    }

    override func mouseDragged(with event: NSEvent) {
        lastHeight = startHeight + (NSEvent.mouseLocation.y - startMouseY)
        model?.host?.resizePanel(to: lastHeight, persist: false)
    }

    override func mouseUp(with event: NSEvent) {
        model?.host?.resizePanel(to: lastHeight, persist: true)
    }
}
