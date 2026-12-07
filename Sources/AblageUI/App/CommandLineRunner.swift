import AblageCore
import AppKit
import Foundation

/// Non-UI command line modes: `--import-paste`, `--list-scenes`.
@MainActor
public enum CommandLineRunner {
    /// Imports a Paste store into the data dir from the environment and prints the summary. Returns the exit code:
    /// 0 done, 1 file missing, 2 import failed, 3 done with errors in single items, 4 Ablage uses the data dir.
    public static func importPaste(
        path: String, dryRun: Bool, importer: PasteImporting = PasteImporter(),
        location: DataLocation = .resolve()
    ) async -> Int32 {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            printError("Keine Datei: \(url.path)")
            return 1
        }
        // The running app would not see the new pinboards and items. A dry run writes nothing.
        if !dryRun, location.isInUse() {
            printError("Ablage läuft und nutzt diesen Datenordner. Erst Ablage beenden oder in Ablage unter Einstellungen > Daten „Aus Paste importieren\u{A0}…“ wählen.")
            return 4
        }
        do {
            let store = try ItemStore(location: location)
            print("Ziel: \(store.location.root.path)")
            let report = try await importer.importStore(at: url, into: store, dryRun: dryRun)
            for line in report.summaryLines { print(line) }
            return report.errors.isEmpty ? 0 : 3
        } catch let error as PasteImportError {
            printError(error.description)
            return 2
        } catch {
            printError("Import fehlgeschlagen: \(error)")
            return 2
        }
    }

    public static func listScenes() -> Int32 {
        for scene in SnapshotRegistry.all { print("\(scene.name)\t\(scene.owner)") }
        return 0
    }

    static func printError(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}
