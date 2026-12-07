import AppKit
import SwiftUI

/// Scrollable, selectable text (rich text keeps its formatting). Read-only; editing is ⌘E.
struct TextPreview: NSViewRepresentable {
    var text: NSAttributedString

    final class Coordinator {
        /// The string shown, compared by identity (texts can be megabytes long).
        var shown: NSAttributedString?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        if let textView = scrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.isRichText = true
            textView.importsGraphics = false
            textView.drawsBackground = false
            textView.textContainerInset = NSSize(width: 20, height: 18)
            textView.textContainer?.lineFragmentPadding = 0
            textView.textContainer?.widthTracksTextView = true
            textView.isAutomaticLinkDetectionEnabled = false
            textView.linkTextAttributes = [.foregroundColor: NSColor.linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue]
            textView.setAccessibilityLabel("Text")
            textView.textStorage?.setAttributedString(text)
            context.coordinator.shown = text
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard context.coordinator.shown !== text, let textView = scrollView.documentView as? NSTextView else { return }
        context.coordinator.shown = text
        textView.textStorage?.setAttributedString(text)
        textView.scroll(.zero)
    }
}
