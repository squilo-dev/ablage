import Foundation
import ImageIO

/// Imports a Paste Core Data store (`db.sqlite`) into Ablage.
@MainActor
public protocol PasteImporting {
    /// Imports items, pinboards and apps from the Paste store at `url` (a copy, never the original).
    /// Idempotent via `importSourceID`. With `dryRun` nothing is written; the report shows what would happen.
    func importStore(at url: URL, into store: ItemStore, dryRun: Bool) async throws -> PasteImportReport
}

/// Paste 7 importer (SPEC §9, format in docs/IMPORT.md).
///
/// `url` is the `db.sqlite` file or its folder. The SQLite file is copied to a private temp folder and only
/// the copy is opened (read-only); `_EXTERNAL_DATA` files are only read. Decoding, classification, blob
/// writes and thumbnails run off the main actor; rows are written on the main actor item by item, so the
/// UI stays responsive and sees the items arrive.
@MainActor
public struct PasteImporter: PasteImporting {
    /// Root for the temporary copy. Default: the system temp folder.
    public var temporaryDirectory: URL?
    /// Called after each item with (done, total).
    public var onProgress: (@MainActor (Int, Int) -> Void)?

    public init(temporaryDirectory: URL? = nil, onProgress: (@MainActor (Int, Int) -> Void)? = nil) {
        self.temporaryDirectory = temporaryDirectory
        self.onProgress = onProgress
    }

    public func importStore(at url: URL, into store: ItemStore, dryRun: Bool) async throws -> PasteImportReport {
        let location = try PasteStoreLocation(url)
        let workDirectory = (temporaryDirectory ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("ablage-paste-import-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: workDirectory) }

        let copy = try await Self.copy(location, into: workDirectory)
        let reader = try PasteStoreReader(
            databaseURL: copy.url, externalDataDirectory: location.externalDataDirectory, hasWAL: copy.hasWAL
        )
        let catalog = try await reader.catalog()
        let run = PasteImportRun(store: store, catalog: catalog, dryRun: dryRun)
        try run.importPinboards()
        await run.importApps()
        for (offset, record) in catalog.items.enumerated() {
            await run.importItem(record, reader: reader)
            onProgress?(offset + 1, catalog.items.count)
        }
        run.orderPinboards()
        return run.report
    }

    @concurrent
    private static func copy(_ location: PasteStoreLocation, into directory: URL) async throws -> (url: URL, hasWAL: Bool) {
        try location.copyDatabase(into: directory)
    }
}

/// State of one import run. Writes nothing when `dryRun` is set.
@MainActor
final class PasteImportRun {
    let store: ItemStore
    let catalog: PasteCatalog
    let dryRun: Bool
    private(set) var report: PasteImportReport

    /// Paste list pk → Ablage pinboard (nil in a dry run for pinboards that would be created).
    private var pinboardIDs: [Int64: PinboardID] = [:]
    /// Paste item pk → Ablage item, for the pinboard order.
    private var itemIDs: [Int64: ItemID] = [:]
    /// Pinboards that received new or merged items in this run.
    private var touchedPinboards: Set<Int64> = []
    /// Dry run: checksums that would be inserted, to predict merges inside the run.
    private var plannedChecksums: Set<String> = []
    /// Paste ids of this store, and those that were written to an Ablage item in this run.
    private let sourceIDs: Set<String>
    private var claimedThisRun: Set<String> = []

    init(store: ItemStore, catalog: PasteCatalog, dryRun: Bool) {
        self.store = store
        self.catalog = catalog
        self.dryRun = dryRun
        sourceIDs = Set(catalog.items.map(\.identifier))
        report = PasteImportReport(dryRun: dryRun)
        report.sourceItems = catalog.items.count
        for record in catalog.items {
            if let kind = PasteItemType(rawType: record.rawType).itemKind { report.sourceByKind[kind, default: 0] += 1 }
            if record.timestamp != nil || catalog.list(record.listPK)?.isPinboard != true { report.sourceInHistory += 1 }
        }
        report.sourcePinboards = catalog.pinboards.map { list in
            .init(name: list.name, count: catalog.items.count(where: { $0.listPK == list.pk }))
        }
    }

    // MARK: Pinboards

    /// Matches Paste pinboards by import id, then by name (Ablage pinboards without import id), else creates them
    /// in Paste's tab order.
    func importPinboards() throws {
        for list in catalog.pinboards {
            let name = list.name.trimmed.isEmpty ? "Pinboard" : list.name.trimmed
            if let existing = store.pinboards.first(where: { $0.importSourceID == list.identifier }) {
                pinboardIDs[list.pk] = existing.id
                report.pinboardsExisting += 1
            } else if let existing = store.pinboards.first(where: {
                $0.importSourceID == nil && $0.name.compare(name, options: .caseInsensitive) == .orderedSame
            }) {
                if !dryRun { try adopt(existing.id, sourceID: list.identifier) }
                pinboardIDs[list.pk] = existing.id
                report.pinboardsExisting += 1
            } else {
                if !dryRun {
                    let color = list.colorCode.map(PasteStoreFormat.pinboardColor(colorCode:))
                        ?? PinboardColor.suggested(forIndex: store.pinboards.count)
                    pinboardIDs[list.pk] = try store.createPinboard(name: name, color: color, importSourceID: list.identifier).id
                }
                report.pinboardsCreated += 1
            }
        }
    }

    /// Records the Paste id on a pinboard the user already made with the same name, so re-runs find it.
    private func adopt(_ id: PinboardID, sourceID: String) throws {
        try store.db.run("UPDATE pinboards SET import_source_id = ? WHERE id = ?", [.text(sourceID), .text(id.uuidString)])
        store.reloadPinboards()
        store.notify(.pinboards)
    }

    // MARK: Apps

    /// Adds source apps that Ablage does not know yet (or knows without icon while Paste has one):
    /// Paste's name, icon and header colour. Apps Ablage already resolved itself stay as they are.
    func importApps() async {
        let used = Set(catalog.items.compactMap(\.appPK))
        for pk in used.sorted() {
            guard let app = catalog.apps[pk] else { continue }
            if let known = store.app(app.bundleID), known.iconPNG != nil || app.iconPNG == nil { continue }
            report.appsAdded += 1
            guard !dryRun else { continue }
            let icon = await Self.scaledIcon(app.iconPNG)
            do {
                try store.upsertApp(AppInfo(
                    bundleID: app.bundleID,
                    name: app.name.isEmpty ? app.bundleID : app.name,
                    iconPNG: icon,
                    headerColorHex: PasteStoreFormat.headerColorHex(rawColor: app.rawColor)
                ))
            } catch {
                report.appsAdded -= 1
                report.errors.append("App \(app.bundleID): \(error)")
            }
        }
    }

    /// Paste stores 256 px icons; Ablage keeps 128 px PNGs.
    @concurrent
    nonisolated static func scaledIcon(_ png: Data?) async -> Data? {
        guard let png, !png.isEmpty,
              let image = ImageProcessing.cgImage(from: png, type: PasteboardTypes.png, maxPixelSize: AppResolver.iconPixelSize)
        else { return nil }
        return ImageProcessing.pngData(image)
    }

    // MARK: Items

    func importItem(_ record: PasteItemRecord, reader: PasteStoreReader) async {
        guard !record.identifier.isEmpty else {
            skip("ohne Kennung")
            return
        }
        if let existing = store.item(importSourceID: record.identifier) {
            report.alreadyImported += 1
            itemIDs[record.pk] = existing.id
            return
        }
        let content: PasteItemContent
        do {
            content = try await reader.content(of: record)
        } catch let error as PastePayloadError {
            skip(error.reason)
            return
        } catch {
            report.errors.append("Eintrag \(record.identifier): \(error)")
            return
        }
        guard !ContentPreparer.withoutMarker(content.snapshot).isEmpty else {
            skip("leerer Inhalt")
            return
        }

        let pasteType = PasteItemType(rawType: record.rawType, previewType: content.preview?.type)
        let list = catalog.list(record.listPK)
        let pinboardList = list?.isPinboard == true ? list : nil
        let pinboardID = pinboardList.flatMap { pinboardIDs[$0.pk] }
        let inHistory = record.timestamp != nil || pinboardList == nil

        if dryRun {
            let classification = await PasteContentPreparation.classification(of: content, pasteType: pasteType)
            if let existing = store.firstItem(checksum: classification.checksum) {
                countMerge(of: record, into: existing)
            } else if !plannedChecksums.insert(classification.checksum).inserted {
                report.merged += 1
            } else {
                report.importedByKind[classification.kind, default: 0] += 1
                countKindChange(from: pasteType, to: classification.kind)
            }
            return
        }

        do {
            let prepared = try await PasteContentPreparation.prepare(content, pasteType: pasteType, preparer: store.preparer)
            let app = record.appPK.flatMap { catalog.apps[$0] }
            let options = InsertOptions(
                source: app.map { SourceApp(bundleID: $0.bundleID, name: $0.name.isEmpty ? $0.bundleID : $0.name) },
                title: record.title,
                createdAt: record.createdAt,
                lastCopiedAt: record.timestamp ?? record.createdAt,
                inHistory: inHistory,
                pinboardID: pinboardID,
                importSourceID: record.identifier,
                deduplicate: true
            )
            let result = try store.insert(prepared, options: options)
            itemIDs[record.pk] = result.item.id
            if let pinboardList { touchedPinboards.insert(pinboardList.pk) }
            switch result {
            case .inserted(let item):
                claimedThisRun.insert(record.identifier)
                report.importedByKind[item.kind, default: 0] += 1
                countKindChange(from: pasteType, to: item.kind)
                try storeLinkPreview(content.preview, for: item, title: prepared.classification.linkTitle)
            case .bumped(let existing):
                countMerge(of: record, into: existing)
            case .alreadyImported:
                report.alreadyImported += 1
            }
        } catch ItemStoreError.emptyContent {
            skip("leerer Inhalt")
        } catch {
            report.errors.append("Eintrag \(record.identifier): \(error)")
        }
    }

    /// Paste's favicon and preview image for links. Marks the link as fetched, so no network request follows.
    private func storeLinkPreview(_ preview: PastePreview?, for item: ClipItem, title: String?) throws {
        guard item.kind == .link, let preview else { return }
        let icon = preview.urlIconData.flatMap { Self.isImage($0) ? $0 : nil }
        let image = preview.urlImageData.flatMap { Self.isImage($0) ? $0 : nil }
        guard icon != nil || image != nil else { return }
        try store.setLinkMetadata(for: item.id, title: title, iconData: icon, imageData: image)
    }

    nonisolated static func isImage(_ data: Data) -> Bool {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(source) > 0
    }

    /// A merge into an item that an earlier run imported from this store was already counted then:
    /// a merged item keeps only the first Paste id, so a re-run cannot find the others by id.
    private func countMerge(of record: PasteItemRecord, into existing: ClipItem) {
        if existing.importSourceID == record.identifier { claimedThisRun.insert(record.identifier) }
        if let sourceID = existing.importSourceID, sourceID != record.identifier, sourceIDs.contains(sourceID),
           !claimedThisRun.contains(sourceID) {
            report.alreadyImported += 1
        } else {
            report.merged += 1
        }
    }

    private func countKindChange(from pasteType: PasteItemType, to kind: ItemKind) {
        guard let original = pasteType.itemKind, original != kind else { return }
        report.kindChanges["\(original.displayName) → \(kind.displayName)", default: 0] += 1
    }

    private func skip(_ reason: String) {
        report.skipped[reason, default: 0] += 1
    }

    // MARK: Pinboard order

    /// Applies Paste's order (`ZDISPLAYORDERINPINBOARD`, ascending = left to right) to pinboards that got
    /// items in this run. Items pinned in Ablage itself follow after them.
    func orderPinboards() {
        guard !dryRun else { return }
        for listPK in touchedPinboards.sorted() {
            guard let boardID = pinboardIDs[listPK] else { continue }
            let ordered = catalog.items
                .filter { $0.listPK == listPK }
                .sorted { ($0.displayOrder, $0.pk) < ($1.displayOrder, $1.pk) }
                .compactMap { itemIDs[$0.pk] }
            do {
                try store.reorderItems(in: boardID, orderedIDs: ordered)
            } catch {
                report.errors.append("Reihenfolge Pinboard: \(error)")
            }
        }
    }
}
