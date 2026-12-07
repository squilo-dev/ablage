import AblageCore
import SwiftUI

/// Tab "Allgemein" (SPEC §8).
struct GeneralSettingsView: View {
    var model: SettingsModel

    var body: some View {
        @Bindable var prefs = model.context.preferences
        Form {
            Section {
                launchAtLogin
                Toggle(isOn: $prefs.showInMenuBar) {
                    Text("In der Menüleiste anzeigen")
                    if !prefs.showInMenuBar { menuBarHint(prefs: prefs) }
                }
                Toggle(isOn: Binding(get: { prefs.soundEffects }, set: { model.setSoundEffects($0) })) {
                    Text("Toneffekte")
                    Text("Systemtöne beim Kopieren und Einfügen.")
                }
            }

            Section("Verlauf") {
                Picker("Verlauf behalten", selection: Binding(
                    get: { prefs.retention },
                    set: { period in Task { await model.requestRetention(period) } }
                )) {
                    ForEach(RetentionPeriod.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .id(model.retentionPickerRevision)
                LabeledContent {
                    Button("Verlauf löschen\u{A0}…") { Task { await model.eraseHistory() } }
                        .disabled(historyCount == 0)
                } label: {
                    Text("Gespeicherter Verlauf")
                    Text("\(historyCountText). Angeheftete Einträge und Pinboards bleiben beim Löschen erhalten.")
                }
                if let error = model.actionError {
                    StatusLine(tone: .error, text: error)
                }
            }

            Section {
                Picker("Einfügen", selection: $prefs.pasteMode) {
                    ForEach(PasteMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.radioGroup)
                Text(pasteModeDescription(prefs.pasteMode))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if prefs.pasteMode == .activeApp { accessibilityStatus(prefs: prefs) }
                Toggle(isOn: $prefs.alwaysPlainText) {
                    Text("Immer als reinen Text einfügen")
                    Text("Ohne Schrift, Farben und Formatierung. Sonst nur mit ⇧↩.")
                }
            }
        }
    }

    private var historyCount: Int { model.context.store.count(in: .history) }

    private var historyCountText: String {
        historyCount == 1 ? "1 Eintrag" : "\(GermanFormat.number(historyCount)) Einträge"
    }

    // MARK: Beim Anmelden öffnen

    @ViewBuilder private var launchAtLogin: some View {
        Toggle(isOn: Binding(
            get: { model.loginItemStatus.isRegistered },
            set: { model.setLaunchAtLogin($0) }
        )) {
            Text("Beim Anmelden öffnen")
            if model.loginItemStatus == .unavailable {
                Text("Nur in der installierten App (Ablage.app) möglich.")
            }
        }
        .disabled(model.loginItemStatus == .unavailable)
        if model.loginItemStatus == .requiresApproval {
            HStack(alignment: .firstTextBaseline) {
                StatusLine(
                    tone: .warning,
                    text: "Wartet auf Freigabe unter Systemeinstellungen > Allgemein > Anmeldeobjekte & Erweiterungen."
                )
                Spacer(minLength: 12)
                Button("Systemeinstellungen öffnen") { model.openLoginItemSettings() }
            }
        }
        if let error = model.loginItemError {
            StatusLine(tone: .error, text: error)
        }
    }

    // MARK: Menüleiste

    private func menuBarHint(prefs: Preferences) -> Text {
        guard let shortcut = model.shortcutText(for: .openPanel), model.registrationFailure(for: .openPanel) == nil else {
            return Text("Ohne Symbol und ohne Tastenkürzel ist die Ablage nur über ablage://show erreichbar. "
                + "Die Einstellungen öffnen sich, wenn Ablage.app erneut geöffnet wird.")
                .foregroundStyle(.orange)
        }
        return Text("Die Ablage bleibt über \(shortcut) erreichbar. "
            + "Die Einstellungen öffnen sich, wenn Ablage.app erneut geöffnet wird.")
    }

    // MARK: Einfügen

    private func pasteModeDescription(_ mode: PasteMode) -> String {
        switch mode {
        case .activeApp: "Fügt die ausgewählten Einträge direkt in die App ein, in der gerade gearbeitet wird."
        case .clipboard: "Legt die ausgewählten Einträge nur in die Zwischenablage. Einfügen dann selbst mit ⌘V."
        }
    }

    @ViewBuilder private func accessibilityStatus(prefs: Preferences) -> some View {
        if model.accessibilityTrusted {
            StatusLine(tone: .ok, text: "Zugriff auf die Bedienungshilfen ist erlaubt.")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                StatusLine(
                    tone: .warning,
                    text: "Kein Zugriff auf die Bedienungshilfen. Bis dahin legt Ablage Einträge nur in die Zwischenablage."
                )
                Text("Nach einer Neuinstallation gilt eine alte Freigabe nicht mehr. Dann Ablage in der Liste entfernen und neu hinzufügen.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Bedienungshilfen erlauben") { model.requestAccessibility() }
                    Button("Systemeinstellungen öffnen") { model.openAccessibilitySettings() }
                }
                // Own row: three buttons in one row get cut off at the window width.
                if prefs.accessibilityPromptSuppressed {
                    Button("Beim Einfügen wieder fragen") { prefs.accessibilityPromptSuppressed = false }
                }
            }
        }
    }
}
