import AppKit
import SwiftUI

/// The preview window: borderless, non-activating, above the panel. It becomes key only when a view inside
/// needs the keyboard (text selection, web page); keys are then routed back to the panel by `PreviewController`.
final class PreviewPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PreviewWindowController {
    let window: PreviewPanel
    private let glass = NSGlassEffectView()

    init(controller: PreviewController) {
        window = PreviewPanel(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        window.isFloatingPanel = true
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.isMovable = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        window.title = "Vorschau"
        window.setAccessibilityLabel("Vorschau")

        let hosting = NSHostingView(rootView: PreviewView(controller: controller))
        hosting.sizingOptions = []
        glass.cornerRadius = PreviewLayout.cornerRadius
        glass.style = .regular
        glass.contentView = hosting
        window.contentView = glass
    }

    var isVisible: Bool { window.isVisible }
    var isKey: Bool { window.isKeyWindow }

    /// Shows the window at `frame` (fade in), or moves it there when it is already visible.
    func show(frame: NSRect, sharing: NSWindow.SharingType) {
        window.sharingType = sharing
        if window.isVisible {
            if window.frame != frame { window.setFrame(frame, display: true) }
            return
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.setFrame(reduceMotion ? frame : frame.offsetBy(dx: 0, dy: -10), display: false)
        window.alphaValue = 0
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.06 : 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1
            window.animator().setFrame(frame, display: true)
        }
    }

    func hide() {
        guard window.isVisible else { return }
        window.orderOut(nil)
        window.alphaValue = 1
    }
}
