import AblageCore
import AppKit
import SwiftUI

/// Inline title editor shown in a card header while renaming (⌘R, click on the title).
///
/// Takes the keyboard when it appears (`FocusedTextField`). ↩ saves, Esc cancels (through the panel key router),
/// leaving the field saves, closing the panel saves (`EditController.commitPendingRename()`), an empty title
/// resets to the type name ("Text", "Bild", …). The typed text lives in `EditController.renameText`.
struct RenameField: View {
    var item: ClipItem
    var controller: EditController
    var size: CGFloat
    var color: Color

    var body: some View {
        let foreground = NSColor(color)
        FocusedTextField(
            placeholder: item.kind.displayName,
            text: Binding(get: { controller.renameText }, set: { controller.renameText = $0 }),
            font: .systemFont(ofSize: size, weight: .semibold),
            textColor: foreground,
            placeholderColor: foreground.withAlphaComponent(0.55),
            onSubmit: commit,
            onEndEditing: commit
        )
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(color.opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(color.opacity(0.55), lineWidth: 1)
        )
        .padding(.leading, -4)
        .accessibilityLabel("Titel")
    }

    /// Saves unless the rename already ended (Esc, ↩, or another card took over).
    private func commit() {
        guard controller.renamingItemID == item.id else { return }
        controller.commitRename(item.id, title: controller.renameText)
    }
}
