import AblageCore
import SwiftUI

/// Content of an editor window: the editor for the kind, a bottom bar with status, Verwerfen and Sichern,
/// and the "Änderungen sichern?" question on top when closing with changes.
struct EditorView: View {
    var session: EditorSession

    var body: some View {
        VStack(spacing: 0) {
            editor
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            EditorBottomBar(session: session)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay {
            if session.isConfirmingClose {
                UnsavedChangesPrompt(session: session)
            }
        }
    }

    @ViewBuilder
    private var editor: some View {
        switch session.content {
        case .text(let document): TextEditorView(document: document, isNew: session.itemID == nil)
        case .link(let document): LinkEditorView(document: document, session: session)
        case .color(let document): ColorEditorView(document: document, session: session)
        case .image(let document): ImageEditorView(document: document, session: session)
        }
    }
}

/// Status on the left (characters, size, messages), Verwerfen and Sichern on the right.
struct EditorBottomBar: View {
    var session: EditorSession

    var body: some View {
        HStack(spacing: 10) {
            status
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Button("Verwerfen") { session.discard() }
                .help(session.hasChanges ? "Änderungen verwerfen und schließen" : "Schließen")
                .disabled(session.isSaving)
            Button("Sichern") { session.saveAndClose() }
                .buttonStyle(.borderedProminent)
                .help("Sichern (⌘S)")
                .disabled(!session.canSave)
        }
        .controlSize(.large)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var status: some View {
        if let error = session.errorMessage {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        } else if session.isSaving {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Wird gesichert\u{A0}…").foregroundStyle(.secondary)
            }
        } else {
            switch session.content {
            case .text(let document):
                Text(GermanFormat.characters(document.characterCount)).foregroundStyle(.secondary)
            case .link(let document):
                if let message = document.validationMessage {
                    Text(message).foregroundStyle(.red)
                } else {
                    Text(document.url.map(GermanFormat.host(of:)) ?? "").foregroundStyle(.secondary)
                }
            case .color(let document):
                Text("RGB \(document.rgb.rgbDescription)").foregroundStyle(.secondary).monospacedDigit()
            case .image(let document):
                ImageStatusLine(document: document, notice: session.notice)
            }
        }
    }
}

/// "Änderungen sichern?" inside the editor window (renders in snapshots, keeps the panel non-activating).
struct UnsavedChangesPrompt: View {
    var session: EditorSession

    var body: some View {
        ZStack {
            Color.black.opacity(0.18)
            VStack(alignment: .leading, spacing: 6) {
                Text(session.itemID == nil ? "Eintrag sichern?" : "Änderungen sichern?")
                    .font(.system(size: 15, weight: .semibold))
                Text(session.itemID == nil
                     ? "Der neue Texteintrag geht sonst verloren."
                     : "Die Änderungen an diesem Eintrag gehen sonst verloren.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Verwerfen") { session.resolveClose(.discard) }
                    Spacer(minLength: 12)
                    Button("Abbrechen") { session.resolveClose(.cancel) }
                    Button("Sichern") { session.resolveClose(.save) }
                        .buttonStyle(.borderedProminent)
                }
                .controlSize(.large)
                .padding(.top, 12)
            }
            .padding(20)
            .frame(width: 340)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
            )
        }
    }
}
