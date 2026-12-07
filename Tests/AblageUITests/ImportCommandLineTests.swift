import Foundation
import Testing
@testable import AblageCore
@testable import AblageUI

/// `Ablage --import-paste` while the app uses the same data dir.
@Suite("Import auf der Kommandozeile")
@MainActor
struct ImportCommandLineTests {
    /// Counts calls instead of importing.
    final class CountingImporter: PasteImporting {
        var calls = 0

        func importStore(at url: URL, into store: ItemStore, dryRun: Bool) async throws -> PasteImportReport {
            calls += 1
            return PasteImportReport(dryRun: dryRun)
        }
    }

    private func makeSource(in dir: TempDir) throws -> String {
        let source = dir.url.appendingPathComponent("paste-kopie.sqlite")
        try Data().write(to: source)
        return source.path
    }

    @Test func importIsRefusedWhileAnotherStoreUsesTheDataDir() async throws {
        let dir = TempDir()
        let location = DataLocation(root: dir.url.appendingPathComponent("daten", isDirectory: true))
        let source = try makeSource(in: dir)
        let importer = CountingImporter()
        let running = try ItemStore(location: location)   // stands in for the running app

        #expect(await CommandLineRunner.importPaste(path: source, dryRun: false, importer: importer, location: location) == 4)
        #expect(importer.calls == 0)
        // A dry run writes nothing and may run.
        #expect(await CommandLineRunner.importPaste(path: source, dryRun: true, importer: importer, location: location) == 0)
        #expect(importer.calls == 1)
        _ = running
    }

    @Test func importRunsWhenTheDataDirIsFree() async throws {
        let dir = TempDir()
        let location = DataLocation(root: dir.url.appendingPathComponent("daten", isDirectory: true))
        let source = try makeSource(in: dir)
        let importer = CountingImporter()
        do { _ = try ItemStore(location: location) }   // opened and closed again
        #expect(!location.isInUse())
        #expect(await CommandLineRunner.importPaste(path: source, dryRun: false, importer: importer, location: location) == 0)
        #expect(importer.calls == 1)
    }
}
