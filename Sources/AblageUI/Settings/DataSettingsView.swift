import AblageCore
import SwiftUI

/// Tab "Daten" (SPEC §8, §9): import from Paste, storage, data folder.
struct DataSettingsView: View {
    var model: SettingsModel

    var body: some View {
        Form {
            Section("Import") {
                LabeledContent {
                    Button("Aus Paste importieren\u{A0}…") { Task { await model.importFromPaste() } }
                        .disabled(model.importState == .running)
                } label: {
                    Text("Paste")
                    Text("Übernimmt Verlauf und Pinboards aus einer Paste-Datenbank (db.sqlite). "
                        + "Schon importierte Einträge werden übersprungen.")
                }
                importStatus
            }

            Section("Speicher") {
                LabeledContent {
                    Text(stats.map { GermanFormat.number($0.itemCount) } ?? "…")
                        .monospacedDigit()
                } label: {
                    Text("Einträge")
                    if let stats { Text(Self.itemBreakdown(stats)) }
                }
                LabeledContent {
                    Text(stats.map { Self.bytes($0.totalBytes) } ?? "…")
                        .monospacedDigit()
                } label: {
                    Text("Speicherbelegung")
                    if let stats {
                        Text("Datenbank \(Self.bytes(stats.databaseBytes)), Dateien \(Self.bytes(stats.blobBytes))")
                    }
                }
                LabeledContent {
                    Button("Im Finder zeigen") { model.revealDataFolder() }
                } label: {
                    Text("Datenordner")
                    Text(model.dataFolderPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(model.dataFolderPath)
                }
            }
        }
        .task(id: model.context.store.revision) { await model.loadStats() }
    }

    private var stats: StoreStats? { model.stats }

    @ViewBuilder private var importStatus: some View {
        switch model.importState {
        case .idle:
            EmptyView()
        case .running:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Import läuft\u{A0}…").foregroundStyle(.secondary)
            }
        case .finished(let report):
            ImportReportView(report: report)
        case .failed(let message):
            StatusLine(tone: .error, text: message)
        }
    }

    /// "Verlauf 300, angeheftet 43, 3 Pinboards"
    static func itemBreakdown(_ stats: StoreStats) -> String {
        let boards = stats.pinboardCount == 1 ? "1 Pinboard" : "\(GermanFormat.number(stats.pinboardCount)) Pinboards"
        return "Verlauf \(GermanFormat.number(stats.historyCount)), angeheftet \(GermanFormat.number(stats.pinnedCount)), \(boards)"
    }

    /// "57,9 MB"
    static func bytes(_ count: Int) -> String {
        Int64(count).formatted(.byteCount(style: .file).locale(Locale(identifier: "de_DE")))
    }
}

/// Result of an import: the Core summary lines (counts only, no contents).
struct ImportReportView: View {
    var report: PasteImportReport

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StatusLine(
                tone: report.errors.isEmpty ? .ok : .warning,
                text: report.summaryLines.first ?? "Import abgeschlossen."
            )
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(report.summaryLines.dropFirst().enumerated()), id: \.offset) { _, line in
                    Text(line.trimmingCharacters(in: .whitespaces))
                        .padding(.leading, line.hasPrefix("  ") ? 14 : 0)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.leading, 24)
            .textSelection(.enabled)
        }
    }
}
