import AblageCore
import SwiftUI

/// Tab "Tastenkürzel" (SPEC §8): recorder per configurable shortcut, reset with confirmation.
struct ShortcutSettingsView: View {
    var model: SettingsModel

    var body: some View {
        Form {
            Section {
                ForEach(ShortcutAction.allCases, id: \.self) { action in
                    ShortcutRow(model: model, action: action)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("„Ablage öffnen“ gilt in allen Apps, die Pinboard-Kürzel in der geöffneten Ablage. "
                        + "Zum Ändern ins Feld klicken und die Tasten drücken. ⌫ entfernt das Kürzel, Esc bricht ab.")
                    Text("Ob eine andere App dasselbe Kürzel nutzt, kann Ablage nicht erkennen.")
                    if model.hotKeysDisabled {
                        Text("Globale Kürzel sind in dieser Sitzung abgeschaltet (ABLAGE_DISABLE_HOTKEY).")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                LabeledContent {
                    Button("Auf Standard zurücksetzen\u{A0}…") { Task { await model.resetShortcuts() } }
                        .disabled(isDefault)
                } label: {
                    Text("Standardkürzel")
                    Text(ShortcutAction.allCases.map { model.layout.displayString(for: $0.defaultShortcut) }
                        .joined(separator: ", "))
                }
            }
        }
    }

    private var isDefault: Bool {
        let prefs = model.context.preferences
        return ShortcutAction.allCases.allSatisfy { prefs.shortcut(for: $0) == $0.defaultShortcut }
    }
}

/// One shortcut: name, recorder field and the message from the last recording or the registration.
struct ShortcutRow: View {
    var model: SettingsModel
    var action: ShortcutAction

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent {
                ShortcutRecorderField(model: model, action: action)
            } label: {
                Text(action.displayName)
            }
            if let notice = model.recordingNotice(for: action) {
                StatusLine(tone: notice.tone, text: notice.text)
            }
            if let notice = model.registrationNotice(for: action) {
                StatusLine(tone: notice.tone, text: notice.text)
            }
        }
    }
}

/// The recorder: shows the shortcut, "Keine" or the keys held while recording. Click starts recording,
/// the x button clears.
struct ShortcutRecorderField: View {
    var model: SettingsModel
    var action: ShortcutAction

    private var isRecording: Bool { model.recorder.action == action }
    private var text: String? { model.shortcutText(for: action) }

    var body: some View {
        HStack(spacing: 0) {
            Button { model.toggleRecording(action) } label: {
                label
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(action.displayName)
            .accessibilityValue(text ?? "Keine")
            .accessibilityHint("Klicken und neues Kürzel drücken")

            if isRecording || text != nil {
                Button { model.clearButtonClicked(action) } label: {
                    Image(systemName: isRecording ? "xmark.circle" : "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                        .frame(width: 22, height: 24)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(isRecording ? "Abbrechen" : "Kürzel entfernen")
                .accessibilityLabel(isRecording ? "Abbrechen" : "Kürzel entfernen")
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 2)
        .frame(width: 168, height: 26)
        .background(.background, in: .rect(cornerRadius: 7))
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(isRecording ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: isRecording ? 2 : 1)
        }
    }

    @ViewBuilder private var label: some View {
        if isRecording {
            let held = heldModifiers
            Text(held.isEmpty ? "Kürzel drücken" : held + "…")
                .foregroundStyle(.tint)
        } else if let text {
            Text(text)
                .font(.system(size: 13, weight: .medium))
        } else {
            Text("Keine")
                .foregroundStyle(.secondary)
        }
    }

    private var heldModifiers: String {
        let flags = model.recorder.heldModifiers
        var result = ""
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option) { result += "⌥" }
        if flags.contains(.shift) { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }
        return result
    }
}
