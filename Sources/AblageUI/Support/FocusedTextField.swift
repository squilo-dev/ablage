import AppKit
import SwiftUI

/// A one-line text field that takes the keyboard as soon as it appears (inline rename, "Neues Pinboard").
///
/// `@FocusState` set in `onAppear` does not reliably move AppKit's first responder inside the panel:
/// `PanelKeyView`, an AppKit sibling of the hosting view, keeps it, or SwiftUI focuses the search field instead.
/// This field calls `makeFirstResponder` itself once it is in a window, which works the same whether the panel
/// is key or not.
struct FocusedTextField: NSViewRepresentable {
    var placeholder: String
    @Binding var text: String
    var font: NSFont
    var textColor: NSColor = .labelColor
    var placeholderColor: NSColor = .placeholderTextColor
    /// ↩ in the field.
    var onSubmit: () -> Void = {}
    /// Editing ended another way: focus moved elsewhere or the field was removed.
    var onEndEditing: () -> Void = {}
    /// The field got (true) or lost (false) the keyboard.
    var onFocusChange: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> FocusingTextFieldView {
        let field = FocusingTextFieldView()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        let coordinator = context.coordinator
        field.onFocus = { [weak coordinator] in coordinator?.parent.onFocusChange(true) }
        apply(to: field)
        return field
    }

    func updateNSView(_ field: FocusingTextFieldView, context: Context) {
        context.coordinator.parent = self
        apply(to: field)
    }

    private func apply(to field: FocusingTextFieldView) {
        if field.font != font { field.font = font }
        if field.textColor != textColor { field.textColor = textColor }
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: placeholderColor]
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: attributes)
        if field.currentText != text { field.stringValue = text }
    }

    /// As wide as offered, as high as one line of the font.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FocusingTextFieldView, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 120
        return CGSize(width: width, height: ceil(nsView.cell?.cellSize.height ?? nsView.intrinsicContentSize.height))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FocusedTextField

        init(parent: FocusedTextField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? FocusingTextFieldView else { return }
            parent.text = field.currentText
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            parent.onFocusChange(false)
            let movement = notification.userInfo?["NSTextMovement"] as? Int
            if movement == NSTextMovement.return.rawValue {
                parent.onSubmit()
            } else {
                parent.onEndEditing()
            }
        }
    }
}

/// The AppKit side of `FocusedTextField`: claims first responder once, when it first lands in a window.
final class FocusingTextFieldView: NSTextField {
    var onFocus: (() -> Void)?
    private var didClaimFocus = false

    /// The text including what is being typed (and composed) right now, without ending the editing session.
    var currentText: String { currentEditor()?.string ?? stringValue }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !didClaimFocus else { return }
        didClaimFocus = true
        claimFocus()
        // SwiftUI may still be placing the view; make sure once it has settled.
        Task { @MainActor [weak self] in self?.claimFocus() }
    }

    private func claimFocus() {
        guard let window, currentEditor() == nil else { return }
        window.makeFirstResponder(self)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }
}
