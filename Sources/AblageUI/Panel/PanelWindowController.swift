import AblageCore
import AppKit
import SwiftUI

/// The non-activating panel window (SPEC §5).
final class AblagePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// First responder while no text field has focus. Without it AppKit focuses the search field when the panel
/// becomes key, and ←/→ would move the caret instead of the selection.
final class PanelKeyView: NSView {
    override var acceptsFirstResponder: Bool { true }
}

/// Shows, hides, positions and resizes the panel; routes keys to `PanelModel`; hides on outside clicks and when
/// another app activates. The panel never activates Ablage, so the previous app stays frontmost and gets the paste.
@MainActor
public final class PanelWindowController: NSObject {
    public let model: PanelModel
    let panel: AblagePanel
    private let glass: NSGlassEffectView
    private let keyView = PanelKeyView()
    private var keyMonitor: Any?
    private var outsideClickMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var screen: NSScreen?
    private let slide = PanelSlideAnimator()

    public init(model: PanelModel) {
        self.model = model
        panel = AblagePanel(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: PanelMetrics.defaultHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        glass = NSGlassEffectView()
        super.init()
        configurePanel()
        model.onFocusStrip = { [weak self] in
            guard let self else { return }
            self.panel.makeFirstResponder(self.keyView)
        }
    }

    public var isVisible: Bool { panel.isVisible }

    private func configurePanel() {
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.title = "Ablage"
        panel.setAccessibilityLabel("Ablage")

        let hosting = NSHostingView(rootView: PanelView(model: model))
        hosting.sizingOptions = []
        let container = NSView()
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(keyView)
        container.addSubview(hosting)
        glass.cornerRadius = 26
        glass.style = .regular
        glass.contentView = container
        panel.contentView = glass
        panel.initialFirstResponder = keyView
    }

    // MARK: Show / hide

    public func toggle(list: ItemList? = nil) {
        if panel.isVisible { hide() } else { show(list: list) }
    }

    public func show(list: ItemList? = nil) {
        let target = NSWorkspace.shared.frontmostApplication.flatMap { app -> SourceApp? in
            app.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : AppResolver.sourceApp(for: app)
        }
        if panel.isVisible {
            if let list { model.show(list: list) }
            panel.makeKey()
            return
        }
        model.prepareForShow(list: list, targetApp: target)
        screen = Self.screenWithMouse()
        applySharingType()
        let frame = panelFrame(height: CGFloat(model.context.preferences.panelHeight))
        glass.cornerRadius = PanelMetrics(height: frame.height).panelCornerRadius
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // Reduce Motion: fade in place, no movement.
            panel.setFrame(frame, display: false)
            panel.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.08
                panel.animator().alphaValue = 1
            }
        } else {
            slide.slideIn(panel, to: frame)
        }
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(keyView)
        installMonitors()
    }

    public func hide() {
        guard panel.isVisible else { return }
        removeMonitors()
        slide.stop()
        panel.orderOut(nil)
        panel.alphaValue = 1
        model.didHide()
    }

    /// "Bei Bildschirmfreigabe anzeigen" off: hidden from screen sharing, recordings and screenshots.
    func applySharingType() {
        panel.sharingType = model.context.preferences.windowSharingType
    }

    // MARK: Geometry

    static func screenWithMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }

    /// Full width of the visible screen area, anchored at the bottom with a margin.
    func panelFrame(height: CGFloat) -> NSRect {
        let visible = (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let margin = PanelMetrics.screenMargin
        let clamped = Self.clampedHeight(height, visibleHeight: visible.height)
        return NSRect(x: visible.minX + margin, y: visible.minY + margin,
                      width: visible.width - 2 * margin, height: clamped)
    }

    static func clampedHeight(_ height: CGFloat, visibleHeight: CGFloat) -> CGFloat {
        let maximum = max(CGFloat(Preferences.minimumPanelHeight), (visibleHeight * 0.6).rounded())
        return min(max(height.rounded(), CGFloat(Preferences.minimumPanelHeight)), maximum)
    }

    func resize(to height: CGFloat, persist: Bool) {
        slide.finish()
        let frame = panelFrame(height: height)
        panel.setFrame(frame, display: true)
        glass.cornerRadius = PanelMetrics(height: frame.height).panelCornerRadius
        if persist { model.context.preferences.panelHeight = Double(frame.height) }
    }

    // MARK: Event monitors

    private func installMonitors() {
        removeMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, event.window === self.panel else { return false }
                return self.handleKey(event)
            }
            return handled ? nil : event
        }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let isSelf = app?.processIdentifier == ProcessInfo.processInfo.processIdentifier
            MainActor.assumeIsolated {
                if !isSelf { self?.hide() }
            }
        }
    }

    private func removeMonitors() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        keyMonitor = nil
        outsideClickMonitor = nil
        activationObserver = nil
    }

    /// Returns true when the key was handled by the panel.
    func handleKey(_ event: NSEvent) -> Bool {
        let prefs = model.context.preferences
        let context = PanelKeyContext(
            textFocus: textFocus(),
            openPanel: prefs.openPanelShortcut,
            nextList: prefs.nextListShortcut,
            previousList: prefs.previousListShortcut,
            hasMarkedText: (panel.firstResponder as? NSTextView)?.hasMarkedText() ?? false
        )
        guard let command = PanelKeyRouter.command(for: event, context: context) else { return false }
        // A held key: taken, but only commands that may repeat run again.
        if event.isARepeat, !PanelKeyRouter.acceptsRepeat(command) { return true }
        return model.perform(command)
    }

    func textFocus() -> PanelTextFocus {
        guard let editor = panel.firstResponder as? NSTextView, editor.isEditable else { return .none }
        return model.edit.renamingItemID != nil || model.pinboards.capturesTextInput ? .other : .search
    }
}
