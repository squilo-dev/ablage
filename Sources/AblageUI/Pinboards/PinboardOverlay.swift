import AblageCore
import AppKit
import SwiftUI

/// Pinboard sheets, drawn inside the panel like `PanelPromptView` (the panel stays
/// non-activating): "Neues Pinboard", "Pinboard bearbeiten" and the delete question.
/// Low panels get a one-row layout.
struct PinboardOverlay: View {
    var controller: PinboardController

    var body: some View {
        if controller.draft != nil || controller.deletionQuestion != nil {
            ZStack {
                Rectangle()
                    .fill(Color.black.opacity(0.2))
                    .contentShape(.rect)
                    .onTapGesture { cancel() }
                ViewThatFits(in: .vertical) {
                    content(compact: false)
                    content(compact: true)
                }
                .padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder
    private func content(compact: Bool) -> some View {
        if controller.draft != nil {
            PinboardSheet(controller: controller, compact: compact)
                .modifier(SheetCard(compact: compact))
        } else if let question = controller.deletionQuestion {
            PinboardDeleteQuestion(controller: controller, title: question.title, message: question.message,
                                   compact: compact)
                .modifier(SheetCard(compact: compact))
        }
    }

    private func cancel() {
        if controller.draft != nil { controller.cancelDraft() } else { controller.cancelDelete() }
    }
}

/// The rounded card behind a sheet.
private struct SheetCard: ViewModifier {
    var compact: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, compact ? 16 : 22)
            .padding(.vertical, compact ? 10 : 20)
            .background(
                RoundedRectangle(cornerRadius: compact ? 16 : 20, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .shadow(color: .black.opacity(0.3), radius: 18, y: 6)
            )
    }
}

/// "Neues Pinboard" / "Pinboard bearbeiten": name and colour.
struct PinboardSheet: View {
    var controller: PinboardController
    var compact: Bool
    @ViewState private var nameFocused = false

    var body: some View {
        if let draft = controller.draft {
            if compact {
                HStack(spacing: 14) {
                    Text(draft.title).font(.headline).fixedSize()
                    nameField.frame(width: 200)
                    PinboardColorPalette(selection: colorBinding, compact: true)
                    buttons(draft).frame(width: 230)
                }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    Text(draft.title).font(.headline)
                    nameField
                    PinboardColorPalette(selection: colorBinding, compact: false)
                    buttons(draft).padding(.top, 2)
                }
                .frame(width: 340)
            }
        }
    }

    /// Takes the keyboard when the sheet opens (`FocusedTextField`), so typing goes into the name, not the search.
    private var nameField: some View {
        FocusedTextField(
            placeholder: "Name", text: nameBinding, font: .systemFont(ofSize: NSFont.systemFontSize),
            onSubmit: { controller.commitDraft() },
            onFocusChange: { nameFocused = $0 }
        )
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Color.primary.opacity(0.07), in: .rect(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(nameFocused ? 0.6 : 0), lineWidth: 2)
        }
    }

    private func buttons(_ draft: PinboardDraft) -> some View {
        HStack(spacing: 10) {
            PromptButton(title: "Abbrechen", style: .secondary) { controller.cancelDraft() }
            if draft.canCommit {
                PromptButton(title: draft.confirmTitle, style: .primary) { controller.commitDraft() }
            } else {
                PromptButton(title: draft.confirmTitle, style: .secondary) {}
                    .disabled(true)
                    .opacity(0.5)
            }
        }
    }

    private var nameBinding: Binding<String> {
        Binding(
            get: { controller.draft?.name ?? "" },
            set: { controller.draft?.name = String($0.prefix(PinboardController.maximumNameLength)) }
        )
    }

    private var colorBinding: Binding<PinboardColor> {
        Binding(
            get: { controller.draft?.color ?? .blue },
            set: { controller.draft?.color = $0 }
        )
    }
}

/// „X“ löschen? (SPEC §7)
struct PinboardDeleteQuestion: View {
    var controller: PinboardController
    var title: String
    var message: String
    var compact: Bool

    var body: some View {
        if compact {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
                .fixedSize()
                buttons.frame(width: 230)
            }
        } else {
            VStack(spacing: 14) {
                Text(title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                buttons
            }
            .frame(width: 356)
        }
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            PromptButton(title: "Abbrechen", style: .secondary) { controller.cancelDelete() }
            PromptButton(title: "Löschen", style: .destructive) { controller.confirmDelete() }
        }
    }
}

/// The preset colours as round swatches; the chosen one has a ring and a checkmark.
struct PinboardColorPalette: View {
    @Binding var selection: PinboardColor
    var compact: Bool

    var body: some View {
        let size: CGFloat = compact ? 18 : 22
        HStack(spacing: compact ? 7 : 9) {
            ForEach(PinboardColor.allCases, id: \.self) { color in
                Button {
                    selection = color
                } label: {
                    Circle()
                        .fill(color.color)
                        .frame(width: size, height: size)
                        .overlay {
                            if color == selection {
                                Image(systemName: "checkmark")
                                    .font(.system(size: size * 0.5, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(3)
                        .overlay {
                            if color == selection {
                                Circle().strokeBorder(color.color.opacity(0.55), lineWidth: 2)
                            }
                        }
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .help(color.displayName)
                .accessibilityLabel(color.displayName)
                .accessibilityAddTraits(color == selection ? .isSelected : [])
            }
        }
    }
}
