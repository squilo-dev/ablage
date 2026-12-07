import AblageCore
import AppKit
import Carbon.HIToolbox
import SwiftUI

/// What a key does in an editor window.
public enum EditorCommand: Equatable, Sendable {
    case save                     // ⌘S, ⌘↩
    case close                    // Esc, ⌘W (asks when there are changes)
    case toggle(TextStyle)        // ⌘B, ⌘I, ⌘U
    case writingTools             // ⇧⌘E
    case textEdit(TextEditAction) // ⌘A/⌘C/⌘V/⌘X/⌘Z/⇧⌘Z
    case confirmSave              // ↩ while "Änderungen sichern?" is shown
    case cancelPrompt             // Esc while "Änderungen sichern?" is shown
    case swallow                  // other keys while the question is shown
}

/// Maps keys in an editor window. Pure, so it is unit-tested. The editor handles its shortcuts itself: the hidden
/// main menu only has the standard items. Its key equivalents (⌘Q, ⌘,, ⌘W) still fire while Ablage is inactive;
/// ⌘Q asks "Änderungen sichern?" through `AppDelegate.applicationShouldTerminate`.
/// Key codes are US positions (`kVK_ANSI_*`); the window translates letters with `KeyboardLayout.usKeyCode(for:)`
/// first, so ⌘Z is the key labelled "Z" also on QWERTZ.
public enum EditorKeyRouter {
    public static func command(keyCode: UInt16, modifiers rawModifiers: NSEvent.ModifierFlags, kind: EditorKind,
                               isConfirmingClose: Bool, hasMarkedText: Bool) -> EditorCommand? {
        let modifiers = rawModifiers.intersection([.command, .shift, .option, .control])
        let key = Int(keyCode)
        if isConfirmingClose {
            switch (key, modifiers) {
            case (kVK_Escape, []): return .cancelPrompt
            case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []): return .confirmSave
            default: return .swallow
            }
        }
        // Esc during input method composition belongs to the input method.
        if key == kVK_Escape, modifiers.isEmpty { return hasMarkedText ? nil : .close }
        let isText = kind == .text || kind == .newText
        switch (key, modifiers) {
        case (kVK_ANSI_S, [.command]), (kVK_Return, [.command]), (kVK_ANSI_KeypadEnter, [.command]): return .save
        case (kVK_ANSI_W, [.command]): return .close
        case (kVK_ANSI_B, [.command]) where isText: return .toggle(.bold)
        case (kVK_ANSI_I, [.command]) where isText: return .toggle(.italic)
        case (kVK_ANSI_U, [.command]) where isText: return .toggle(.underline)
        case (kVK_ANSI_E, [.command, .shift]) where isText: return .writingTools
        case (kVK_ANSI_A, [.command]): return .textEdit(.selectAll)
        case (kVK_ANSI_C, [.command]): return .textEdit(.copy)
        case (kVK_ANSI_V, [.command]): return .textEdit(.paste)
        case (kVK_ANSI_X, [.command]): return .textEdit(.cut)
        case (kVK_ANSI_Z, [.command]): return .textEdit(.undo)
        case (kVK_ANSI_Z, [.command, .shift]): return .textEdit(.redo)
        default: return nil
        }
    }
}

/// The editor window: a non-activating panel that can become key (text input without activating Ablage).
final class EditorPanel: NSPanel {
    var keyHandler: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let keyHandler, keyHandler(event) { return }
        super.sendEvent(event)
    }
}

/// Shows one editor session in its window, above the Ablage panel.
@MainActor
final class EditorWindowController: NSObject, NSWindowDelegate {
    let session: EditorSession
    let window: EditorPanel

    init(session: EditorSession) {
        self.session = session
        let kind = session.kind
        var style: NSWindow.StyleMask = [.titled, .closable, .nonactivatingPanel]
        if kind.isResizable { style.insert(.resizable) }
        window = EditorPanel(contentRect: CGRect(origin: .zero, size: kind.size), styleMask: style,
                             backing: .buffered, defer: true)
        super.init()
        window.title = kind.title
        window.isFloatingPanel = true
        window.level = .floating
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.contentMinSize = kind.minimumSize
        window.delegate = self
        applySharingType()
        let hosting = NSHostingView(rootView: EditorView(session: session))
        hosting.sizingOptions = []
        window.contentView = hosting
        window.setContentSize(kind.size)
        window.keyHandler = { [weak self] event in
            MainActor.assumeIsolated { self?.handleKey(event) ?? false }
        }
    }

    func show() {
        window.setFrameOrigin(Self.origin(for: window.frame.size))
        window.orderFrontRegardless()
        window.makeKey()
    }

    /// "Bei Bildschirmfreigabe anzeigen", also when it changes while the editor is open.
    func applySharingType() {
        window.sharingType = session.context.preferences.windowSharingType
    }

    func bringToFront() {
        window.orderFrontRegardless()
        window.makeKey()
    }

    func close() {
        window.delegate = nil
        window.keyHandler = nil
        window.orderOut(nil)
        window.close()
    }

    // MARK: NSWindowDelegate

    /// The close button: the session decides (asks when there are changes) and closes the window itself.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let session = session
        Task { @MainActor in session.requestClose() }
        return false
    }

    // MARK: Keys

    private func handleKey(_ event: NSEvent) -> Bool {
        let textView = window.firstResponder as? NSTextView
        guard let command = EditorKeyRouter.command(
            keyCode: KeyboardLayout.current.usKeyCode(for: event.keyCode), modifiers: event.modifierFlags,
            kind: session.kind,
            isConfirmingClose: session.isConfirmingClose, hasMarkedText: textView?.hasMarkedText() ?? false
        ) else { return false }
        switch command {
        case .save: session.saveAndClose()
        case .close: session.requestClose()
        case .toggle(let style):
            guard case .text(let document) = session.content else { return false }
            document.toggle(style)
        case .writingTools:
            guard case .text(let document) = session.content, document.showWritingTools() else {
                NSSound.beep()
                return true
            }
        case .textEdit(let action):
            // Up the responder chain of this window, also when it is not the key window.
            let responder = window.firstResponder ?? window
            if !responder.tryToPerform(action.selector, with: window) { return false }
        case .confirmSave: session.resolveClose(.save)
        case .cancelPrompt: session.resolveClose(.cancel)
        case .swallow: break
        }
        return true
    }

    // MARK: Placement

    /// The visible Ablage panel window, if any.
    static func panelWindow() -> NSWindow? {
        NSApp.windows.first { $0 is AblagePanel && $0.isVisible }
    }

    /// Centred above the Ablage panel (or on the screen with the mouse), inside the visible screen area.
    static func origin(for size: CGSize) -> CGPoint {
        let panelFrame = panelWindow()?.frame
        let screen = panelWindow()?.screen ?? PanelWindowController.screenWithMouse() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        var origin: CGPoint
        if let panelFrame {
            origin = CGPoint(x: panelFrame.midX - size.width / 2, y: panelFrame.maxY + 16)
        } else {
            origin = CGPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
        }
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        return origin
    }
}
