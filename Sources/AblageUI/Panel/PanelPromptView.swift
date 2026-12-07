import AblageCore
import SwiftUI

/// Questions inside the panel: delete confirmation and the direct-paste Accessibility prompt.
/// Low panels (down to `Preferences.minimumPanelHeight`) get a one-row layout, so every button stays reachable.
struct PanelPromptView: View {
    var prompt: PanelPrompt
    var model: PanelModel

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color.black.opacity(0.2))
                .contentShape(.rect)
                .onTapGesture { model.prompt = nil }
            ViewThatFits(in: .vertical) {
                card(compact: false)
                card(compact: true)
            }
            .padding(.vertical, 8)
        }
    }

    private func card(compact: Bool) -> some View {
        Group {
            if compact { compactContent } else { content.frame(width: 356) }
        }
        .padding(.horizontal, compact ? 16 : 22)
        .padding(.vertical, compact ? 10 : 22)
        .background(
            RoundedRectangle(cornerRadius: compact ? 16 : 20, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
                .shadow(color: .black.opacity(0.3), radius: 18, y: 6)
        )
    }

    private var accessibilityTitle: String {
        guard case .accessibility(let appName, _, _) = prompt else { return "" }
        return appName.map { "Direkt in \($0) einfügen?" } ?? "Direkt in die aktive App einfügen?"
    }

    @ViewBuilder
    private var content: some View {
        switch prompt {
        case .confirmDelete(let ids):
            VStack(spacing: 14) {
                Text(GermanFormat.deleteQuestion(count: ids.count))
                    .font(.headline)
                Text(Self.deleteHint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                deleteButtons
            }
        case .accessibility:
            VStack(spacing: 12) {
                Image(systemName: "accessibility")
                    .font(.system(size: 30))
                    .foregroundStyle(Color.accentColor)
                Text(accessibilityTitle)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("Ablage braucht Zugriff auf die Bedienungshilfen, um direkt in andere Apps einzufügen.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 8) {
                    allowButton
                    copyOnlyButton
                    neverAskButton.padding(.top, 2)
                }
                .padding(.top, 4)
            }
        }
    }

    /// One row: question on the left, buttons on the right.
    @ViewBuilder
    private var compactContent: some View {
        switch prompt {
        case .confirmDelete(let ids):
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(GermanFormat.deleteQuestion(count: ids.count)).font(.headline)
                    Text(Self.deleteHint).font(.callout).foregroundStyle(.secondary)
                }
                .fixedSize()
                deleteButtons.frame(width: 230)
            }
        case .accessibility:
            HStack(spacing: 14) {
                Image(systemName: "accessibility")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(accessibilityTitle).font(.headline)
                    Text("Dafür braucht Ablage Zugriff auf die Bedienungshilfen.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .fixedSize()
                HStack(spacing: 10) {
                    allowButton.fixedSize()
                    copyOnlyButton.fixedSize()
                    neverAskButton.fixedSize()
                }
            }
        }
    }

    private static let deleteHint = "Mit ⌘Z lässt sich das Löschen rückgängig machen."

    private var deleteButtons: some View {
        HStack(spacing: 10) {
            PromptButton(title: "Abbrechen", style: .secondary) { model.prompt = nil }
            PromptButton(title: "Löschen", style: .destructive) { model.confirmDelete() }
        }
    }

    private var allowButton: some View {
        PromptButton(title: "Bedienungshilfen erlauben", style: .primary) {
            model.resolveAccessibilityPrompt(.allowAccess)
        }
    }

    private var copyOnlyButton: some View {
        PromptButton(title: "Nicht jetzt, in die Zwischenablage kopieren", style: .secondary) {
            model.resolveAccessibilityPrompt(.copyOnly)
        }
    }

    private var neverAskButton: some View {
        Button("Nicht mehr fragen") { model.resolveAccessibilityPrompt(.neverAsk) }
            .buttonStyle(.plain)
            .font(.callout)
            .foregroundStyle(Color.accentColor)
    }
}

/// A full-width capsule button that renders the same live and in snapshots.
struct PromptButton: View {
    enum Style { case primary, secondary, destructive }
    var title: String
    var style: Style
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(style == .secondary ? .regular : .semibold))
                .foregroundStyle(style == .secondary ? Color.primary : Color.white)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(background, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }

    private var background: Color {
        switch style {
        case .primary: .accentColor
        case .secondary: Color.primary.opacity(0.08)
        case .destructive: .red
        }
    }
}

/// Hint when Ablage may not read the pasteboard (SPEC §2, macOS pasteboard privacy).
struct AccessHintBanner: View {
    var model: PanelModel
    var compact: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .font(.system(size: compact ? 13 : 16))
            VStack(alignment: .leading, spacing: 1) {
                Text("Ablage speichert nichts, solange der Zugriff auf die Zwischenablage fehlt.")
                    .font((compact ? Font.caption : Font.callout).weight(.semibold))
                if !compact {
                    Text("Systemeinstellungen > Datenschutz & Sicherheit > Aus anderen Apps einsetzen: Ablage auf „Erlauben“ stellen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            Button {
                guard !model.context.isSnapshot else { return }
                NSWorkspace.shared.open(PasteboardAccess.privacySettingsURL)
            } label: {
                Text("Systemeinstellungen öffnen")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 12)
                    .frame(height: compact ? 22 : 26)
                    .background(Color.primary.opacity(0.08), in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, compact ? 4 : 7)
        .background(Color.yellow.opacity(0.14), in: .rect(cornerRadius: 12, style: .continuous))
    }
}
