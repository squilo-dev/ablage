import AppKit
import Foundation
import Testing
@testable import AblageCore

/// Opt-in check against a copy of a real Paste store (never the original, never the backup itself):
///
///     ABLAGE_PASTE_STORE_COPY=<copy>/db.sqlite [ABLAGE_PASTE_ROUNDTRIP_OUT=<file.json>] swift test --filter PasteStoreCopy
///
/// Imports twice into a temp store, then copies every item to a named pasteboard and compares the
/// types and bytes with Paste's payload. Prints counts only. The optional JSON holds sha256 hashes per
/// item (no contents) for an independent comparison.
@Suite("PasteStoreCopy")
@MainActor
struct PasteImportStoreCopyTests {
    nonisolated static let storePath = ProcessInfo.processInfo.environment["ABLAGE_PASTE_STORE_COPY"]

    @Test(.enabled(if: storePath != nil))
    func importIsCompleteIdempotentAndRoundTrips() async throws {
        let url = URL(fileURLWithPath: try #require(Self.storePath))
        let (store, dir) = try makeStore()
        let importer = PasteImporter(temporaryDirectory: dir.url)

        let dry = try await importer.importStore(at: url, into: store, dryRun: true)
        #expect(store.count(in: .history) == 0)
        #expect(store.pinboards.isEmpty)

        let first = try await importer.importStore(at: url, into: store, dryRun: false)
        #expect(first.errors.isEmpty)
        #expect(first.skippedCount == 0)
        #expect(first.importedCount + first.merged == first.sourceItems)
        #expect(first.kindChanges.isEmpty)
        #expect(first.importedByKind == dry.importedByKind)
        #expect(first.merged == dry.merged)
        var expectedKinds = first.importedByKind
        for (kind, count) in first.sourceByKind { expectedKinds[kind, default: 0] -= count }
        #expect(expectedKinds.values.reduce(0, +) == -first.merged)
        print("Import: \(first.summaryLines.joined(separator: " | "))")

        let itemCount = await store.stats().itemCount
        let second = try await importer.importStore(at: url, into: store, dryRun: false)
        #expect(second.importedCount == 0)
        #expect(second.merged == 0)
        #expect(second.alreadyImported == second.sourceItems)
        #expect(second.pinboardsCreated == 0)
        #expect(await store.stats().itemCount == itemCount)

        // Paste's payload per Paste id, decoded independently of the store.
        let location = try PasteStoreLocation(url)
        let reader = try PasteStoreReader(
            databaseURL: location.databaseURL, externalDataDirectory: location.externalDataDirectory, hasWAL: false
        )
        let catalog = try await reader.catalog()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let service = PasteService(store: store, pasteboard: pasteboard)

        var compared = 0, mismatched = 0, notOwnItem = 0
        var extraTypes: [String: Int] = [:]
        var hashes: [String: [[[String]]]] = [:]
        for record in catalog.items {
            guard let item = store.item(importSourceID: record.identifier) else {
                notOwnItem += 1   // merged into another Paste item's row
                continue
            }
            let source = try await reader.content(of: record).snapshot
            #expect(service.copy([item.id]))
            let readBack = (pasteboard.pasteboardItems ?? []).map { pbItem in
                pbItem.types.map { ($0.rawValue, pbItem.data(forType: $0) ?? Data()) }
            }
            var same = readBack.count == source.items.count
            for (index, sourceItem) in source.items.enumerated() where index < readBack.count {
                let back = Dictionary(readBack[index], uniquingKeysWith: { first, _ in first })
                for rep in sourceItem.representations where back[rep.type] != rep.data { same = false }
                let sourceTypes = Set(sourceItem.types)
                for type in back.keys where !sourceTypes.contains(type) { extraTypes[type, default: 0] += 1 }
            }
            compared += 1
            if !same { mismatched += 1 }
            hashes[record.identifier] = readBack.map { reps in
                reps.filter { $0.0 != PasteboardTypes.marker }
                    .map { [$0.0, BlobStore.sha256Hex($0.1), String($0.1.count)] }
            }
        }
        print("Rundgang: \(compared) verglichen, \(mismatched) abweichend, \(notOwnItem) zusammengeführt, Zusatztypen: \(extraTypes)")
        #expect(mismatched == 0)
        #expect(compared + notOwnItem == catalog.items.count)

        if let out = ProcessInfo.processInfo.environment["ABLAGE_PASTE_ROUNDTRIP_OUT"] {
            let data = try JSONSerialization.data(withJSONObject: hashes, options: [.sortedKeys])
            try data.write(to: URL(fileURLWithPath: out))
        }
    }
}
