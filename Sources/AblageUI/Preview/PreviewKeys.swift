import AppKit
import Carbon.HIToolbox
import WebKit

/// The view in the preview window that has the keyboard (after a click into it).
@MainActor
struct PreviewFocus {
    enum Kind: Equatable {
        case other
        /// A text view of the preview (text, values): ⌘C and ⌘A act on its selection.
        case text
        /// The embedded web page of a link. `editable`: a field on the page has focus.
        case webPage(editable: Bool)
    }

    var kind: Kind
    /// The focused view that receives copy and select all.
    var view: NSView?

    init(kind: Kind, view: NSView? = nil) {
        self.kind = kind
        self.view = view
    }

    init(responder: NSResponder?) {
        if let textView = responder as? NSTextView {
            self.init(kind: .text, view: textView)
            return
        }
        var view = responder as? NSView
        while let current = view {
            if let webView = current as? WKWebView {
                // WebKit gives a web view an input context only while an editable element on the page has focus.
                self.init(kind: .webPage(editable: webView.inputContext != nil), view: webView)
                return
            }
            view = current.superview
        }
        self.init(kind: .other)
    }

    /// True while a page field composes text with an input method (Esc then cancels the composition).
    var isComposing: Bool {
        guard case .webPage(editable: true) = kind, let client = view as? NSTextInputClient else { return false }
        return client.hasMarkedText()
    }
}

/// What happens with a key typed in the preview window.
enum PreviewKeyAction: Equatable {
    /// The focused view handles it (typing and shortcuts in a field of the web page).
    case keep
    /// Copy or select all in the focused view.
    case copy
    case selectAll
    /// Goes to the panel (Space, Esc, ←/→, ↩, letters start a search, ⌘C copies the item).
    case panel

    static func of(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String?,
                   focus: PreviewFocus.Kind, composing: Bool = false) -> PreviewKeyAction {
        let isEscape = Int(keyCode) == kVK_Escape
        if case .webPage(editable: true) = focus {
            // A field of the page has focus: every key goes to the page; Esc closes the preview unless it ends
            // an input method composition.
            return isEscape && !composing ? .panel : .keep
        }
        let flags = modifiers.intersection([.command, .shift, .option, .control])
        if focus != .other, flags == .command {
            switch characters?.lowercased() {
            case "c": return .copy
            case "a": return .selectAll
            default: break
            }
        }
        return .panel
    }
}
