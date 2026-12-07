import AblageCore
import AppKit
import SwiftUI

/// The search field in the panel toolbar (left slot): magnifier, filter tokens, text, close button.
/// Focus follows `SearchController.isFieldFocused`; the suggestion popup is drawn by `SearchOverlays`.
struct SearchFieldView: View {
    @Bindable var controller: SearchController
    var compact: Bool
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            ForEach(controller.tokens, id: \.key) { token in
                TokenChip(token: token, controller: controller, compact: compact)
            }
            TextField(controller.tokens.isEmpty ? "Suchen" : "", text: $controller.text)
                .textFieldStyle(.plain)
                .focused($focused)
                .frame(minWidth: 40)
            if controller.isActive {
                Button {
                    controller.close()
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Suche schließen")
            }
        }
        .font(compact ? .callout : .body)
        .padding(.horizontal, 10)
        .frame(height: compact ? 26 : 30)
        .frame(width: Self.width(for: controller, compact: compact))
        .background(.primary.opacity(controller.isActive ? 0.09 : 0.07), in: .capsule)
        .onChange(of: controller.isFieldFocused) { _, newValue in
            if focused != newValue { focused = newValue }
        }
        .onChange(of: focused) { _, newValue in
            if controller.isFieldFocused != newValue { controller.isFieldFocused = newValue }
            guard newValue else { return }
            if !controller.isActive { controller.activate() }
            if controller.wantsCaretAtEnd {
                controller.wantsCaretAtEnd = false
                // AppKit selects the whole text when a field becomes first responder; typing on must append.
                DispatchQueue.main.async {
                    NSApp.sendAction(#selector(NSResponder.moveToEndOfDocument(_:)), to: nil, from: nil)
                }
            }
        }
    }

    /// Field width: grows with the tokens up to a limit, so the centred tabs stay free.
    static func width(for controller: SearchController, compact: Bool) -> CGFloat {
        guard controller.isActive else { return compact ? 180 : 200 }
        let base: CGFloat = compact ? 260 : 300
        let tokens = controller.tokens.reduce(0) { $0 + TokenChip.estimatedWidth($1, compact: compact) }
        return min(base + tokens, compact ? 400 : 460)
    }
}
