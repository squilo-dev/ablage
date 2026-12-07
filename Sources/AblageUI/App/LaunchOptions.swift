import Foundation

/// Command line of the `Ablage` executable (SPEC §2).
public enum LaunchMode: Equatable, Sendable {
    /// Normal start: menu bar app.
    case app
    /// `--snapshot <dir> [--scene <name>] [--appearance light|dark|both]`
    case snapshot(directory: String, scene: String?, appearances: [SnapshotAppearance])
    /// `--import-paste <path> [--dry-run]`
    case importPaste(path: String, dryRun: Bool)
    /// `--list-scenes`
    case listScenes
    case help
    case invalid(String)

    public static let usage = """
        Ablage: Zwischenablage-Verlauf für macOS

          Ablage                                   App starten (Menüleiste)
          Ablage --snapshot <ordner> [--scene <name>] [--appearance light|dark|both]
                                                   Szenen als PNG (@2x) rendern und beenden
          Ablage --list-scenes                     Registrierte Szenen auflisten
          Ablage --import-paste <db.sqlite> [--dry-run]
                                                   Verlauf und Pinboards aus Paste importieren und beenden

        Umgebung: ABLAGE_DATA_DIR, ABLAGE_PASTEBOARD, ABLAGE_DISABLE_HOTKEY=1, ABLAGE_DOCK_ICON=1
        """

    public static func parse(_ arguments: [String]) -> LaunchMode {
        var args = Array(arguments.dropFirst())
        // Launch Services may add -psn_… or -NSDocumentRevisionsDebugMode; ignore those.
        args.removeAll { $0.hasPrefix("-psn_") }
        if let index = args.firstIndex(where: { $0.hasPrefix("-NS") || $0.hasPrefix("-Apple") }) {
            args.removeSubrange(index..<min(index + 2, args.count))
        }
        guard let first = args.first else { return .app }

        func value(after flag: String) -> String?? {
            guard let index = args.firstIndex(of: flag) else { return .none }
            let next = index + 1
            guard next < args.count, !args[next].hasPrefix("--") else { return .some(nil) }
            return .some(args[next])
        }

        switch first {
        case "--help", "-h":
            return .help
        case "--list-scenes":
            return .listScenes
        case "--snapshot":
            guard case .some(.some(let directory)) = value(after: "--snapshot") else {
                return .invalid("--snapshot braucht einen Ordner.")
            }
            var scene: String?
            switch value(after: "--scene") {
            case .none: scene = nil
            case .some(.none): return .invalid("--scene braucht einen Namen.")
            case .some(.some(let name)): scene = name
            }
            var appearances: [SnapshotAppearance] = [.light, .dark]
            switch value(after: "--appearance") {
            case .none: break
            case .some(.none): return .invalid("--appearance braucht light, dark oder both.")
            case .some(.some(let raw)):
                switch raw.lowercased() {
                case "light": appearances = [.light]
                case "dark": appearances = [.dark]
                case "both": appearances = [.light, .dark]
                default: return .invalid("Unbekannte Darstellung: \(raw)")
                }
            }
            return .snapshot(directory: directory, scene: scene, appearances: appearances)
        case "--import-paste":
            guard case .some(.some(let path)) = value(after: "--import-paste") else {
                return .invalid("--import-paste braucht den Pfad zur Paste-Datenbank.")
            }
            return .importPaste(path: path, dryRun: args.contains("--dry-run"))
        default:
            return first.hasPrefix("-") ? .invalid("Unbekannte Option: \(first)") : .app
        }
    }
}

public enum SnapshotAppearance: String, Sendable, CaseIterable {
    case light, dark
}
