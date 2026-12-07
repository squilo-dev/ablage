import AblageCore
import AppKit
import SwiftUI

/// "Text bearbeiten" / "Neuer Texteintrag": format bar (Fett, Kursiv, Unterstrichen, Durchgestrichen,
/// Schreibtools) above a rich text view.
struct TextEditorView: View {
    var document: TextDocument
    var isNew: Bool

    var body: some View {
        VStack(spacing: 0) {
            FormatBar(document: document)
            Divider()
            RichTextView(document: document)
                .overlay(alignment: .topLeading) {
                    if isNew, document.characterCount == 0 {
                        Text("Text eingeben")
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 21)
                            .padding(.top, 14)
                            .allowsHitTesting(false)
                    }
                }
        }
    }
}

struct FormatBar: View {
    var document: TextDocument

    var body: some View {
        HStack(spacing: 4) {
            ForEach(TextStyle.allCases, id: \.self) { style in
                Button {
                    document.toggle(style)
                } label: {
                    Image(systemName: style.symbol)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 30, height: 26)
                }
                .buttonStyle(FormatButtonStyle(isActive: document.activeStyles.contains(style)))
                .help(style.help)
                .accessibilityLabel(style.title)
            }
            Divider()
                .frame(height: 18)
                .padding(.horizontal, 6)
            let available = TextDocument.writingToolsAvailable
            Button {
                document.showWritingTools()
            } label: {
                Label("Schreibtools", systemImage: "apple.writing.tools")
                    .font(.system(size: 13))
                    .padding(.horizontal, 8)
                    .frame(height: 26)
            }
            .buttonStyle(FormatButtonStyle(isActive: false))
            .disabled(!available)
            .help(available ? "Schreibtools (⇧⌘E)" : "Schreibtools sind auf diesem Mac nicht verfügbar.")
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }
}

/// Flat toolbar button; filled with the accent colour while its style is active.
struct FormatButtonStyle: ButtonStyle {
    var isActive: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isActive ? Color.accentColor : Color.primary)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(fill(pressed: configuration.isPressed))
            )
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }

    private func fill(pressed: Bool) -> Color {
        if pressed { return Color.primary.opacity(0.14) }
        return isActive ? Color.accentColor.opacity(0.18) : Color.clear
    }
}

/// `NSTextView` with rich text, undo, Writing Tools and dark mode colour mapping, bound to a `TextDocument`.
struct RichTextView: NSViewRepresentable {
    var document: TextDocument

    func makeCoordinator() -> Coordinator { Coordinator(document: document) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        guard let textView = scroll.documentView as? NSTextView else { return scroll }
        textView.isRichText = true
        textView.importsGraphics = true
        textView.allowsUndo = true
        textView.usesFontPanel = false
        textView.usesInspectorBar = false
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        // Black text reads as white in dark mode without changing the stored colours.
        textView.usesAdaptiveColorMappingForDarkAppearance = true
        textView.textContainerInset = NSSize(width: 16, height: 14)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = true
        textView.writingToolsBehavior = .complete
        textView.font = TextFormatting.baseFont
        textView.delegate = context.coordinator
        textView.setAccessibilityLabel("Text")
        document.attach(textView)
        if let storage = textView.textStorage { context.coordinator.observe(storage) }
        context.coordinator.focus(textView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {}

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.stopObserving()
        if let textView = scroll.documentView as? NSTextView { coordinator.document.detach(textView) }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let document: TextDocument
        private var storageObserver: NSObjectProtocol?

        init(document: TextDocument) {
            self.document = document
        }

        /// Every change of the text storage: typing, formatting, undo and redo, Writing Tools.
        /// (`textDidChange` is not sent for undoing attribute changes.)
        func observe(_ storage: NSTextStorage) {
            stopObserving()
            storageObserver = NotificationCenter.default.addObserver(
                forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: nil
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.document.contentDidChange() }
            }
        }

        func stopObserving() {
            if let storageObserver { NotificationCenter.default.removeObserver(storageObserver) }
            storageObserver = nil
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            document.selectionDidChange()
        }

        func textViewDidChangeTypingAttributes(_ notification: Notification) {
            document.selectionDidChange()
        }

        /// The text view takes the keyboard as soon as it is in a window.
        func focus(_ textView: NSTextView) {
            Task { @MainActor [weak textView] in
                guard let textView, let window = textView.window else { return }
                window.makeFirstResponder(textView)
            }
        }
    }
}
