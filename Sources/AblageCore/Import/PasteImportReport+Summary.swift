import Foundation

extension PasteImportReport {
    /// German summary lines for the CLI (`--import-paste`) and the settings window. Counts only, no contents.
    public var summaryLines: [String] {
        var lines: [String] = []
        lines.append(dryRun ? "Probelauf, nichts gespeichert." : "Import abgeschlossen.")
        var source = "In Paste: \(sourceItems) Einträge, davon \(sourceInHistory) im Verlauf"
        for pinboard in sourcePinboards { source += ", \(pinboard.count) in „\(pinboard.name)“" }
        lines.append(source)
        lines.append(dryRun ? "Würde importieren: \(importedCount)" : "Importiert: \(importedCount)")
        for kind in ItemKind.allCases {
            if let count = importedByKind[kind], count > 0 { lines.append("  \(kind.displayName): \(count)") }
        }
        if alreadyImported > 0 { lines.append("Schon importiert: \(alreadyImported)") }
        if merged > 0 { lines.append("Mit vorhandenen Einträgen zusammengeführt: \(merged)") }
        if !kindChanges.isEmpty {
            lines.append("Anderer Typ als in Paste: \(kindChanges.values.reduce(0, +))")
            for (change, count) in kindChanges.sorted(by: { $0.key < $1.key }) { lines.append("  \(change): \(count)") }
        }
        lines.append("Pinboards neu: \(pinboardsCreated), vorhanden: \(pinboardsExisting)")
        if appsAdded > 0 { lines.append("Apps neu: \(appsAdded)") }
        if skippedCount > 0 {
            lines.append("Übersprungen: \(skippedCount)")
            for (reason, count) in skipped.sorted(by: { $0.key < $1.key }) { lines.append("  \(reason): \(count)") }
        }
        if !errors.isEmpty {
            lines.append("Fehler: \(errors.count)")
            for error in errors.prefix(20) { lines.append("  \(error)") }
        }
        return lines
    }
}
