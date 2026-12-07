import AblageCore
import SwiftUI

/// Tab "Datenschutz" (SPEC §8).
struct PrivacySettingsView: View {
    var model: SettingsModel

    var body: some View {
        @Bindable var prefs = model.context.preferences
        Form {
            Section {
                Toggle(isOn: $prefs.linkPreviews) {
                    Text("Linkvorschauen laden")
                    Text("Lädt Titel und Bild der Seite aus dem Netz. Das kann Einmal-Links auslösen, "
                        + "etwa Anmelde- oder Bestätigungslinks, und wird von Seiten mitgezählt.")
                }
                Toggle(isOn: $prefs.showDuringScreenSharing) {
                    Text("Bei Bildschirmfreigabe anzeigen")
                    Text(prefs.showDuringScreenSharing
                        ? "Andere sehen die Ablage, wenn der Bildschirm geteilt oder aufgenommen wird."
                        : "Bei Bildschirmfreigabe und Bildschirmaufnahmen sehen andere die Ablage nicht.")
                }
            }

            Section("Zugriff auf die Zwischenablage") {
                StatusLine(tone: tone, text: statusText)
                if model.pasteboardAccess != .allowed {
                    Text("Systemeinstellungen > Datenschutz & Sicherheit > Aus anderen Apps einsetzen: "
                        + "Ablage auf „Erlauben“ stellen.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button("Systemeinstellungen öffnen") { model.openPasteboardSettings() }
                }
            }
        }
    }

    private var tone: StatusLine.Tone {
        switch model.pasteboardAccess {
        case .allowed: .ok
        case .notDetermined: .info
        case .ask, .denied: .warning
        }
    }

    private var statusText: String {
        switch model.pasteboardAccess {
        case .allowed: "Erlaubt. Ablage speichert, was kopiert wird."
        case .notDetermined: "Noch nicht festgelegt. macOS fragt beim ersten Kopieren nach."
        case .ask: "Auf „Fragen“ gestellt. Ablage speichert nichts, solange der Zugriff nicht erlaubt ist."
        case .denied: "Nicht erlaubt. Ablage speichert nichts, solange der Zugriff fehlt."
        }
    }
}
