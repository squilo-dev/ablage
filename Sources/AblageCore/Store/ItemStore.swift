import Foundation
import Observation
import os

/// The main data API: items, representations, pinboards, apps.
///
/// Threading: `@MainActor`. All SQLite access happens on the main actor (queries are paged and fast).
/// Expensive work (classification, hashing, blob writes, thumbnails, GC file scans) runs off the main
/// actor inside the async methods.
///
/// Change notification, two ways:
/// - `revision` (Observation): increments on every change. Every read method touches `revision`,
///   so a SwiftUI body or `withObservationTracking` block that reads items re-runs automatically.
/// - `changes()`: an `AsyncStream<StoreChange>` per subscriber with what changed (for services such as
///   OCR or link previews that react to new items).
///
/// Reads never throw (errors are logged, an empty result is returned). Writes throw `DatabaseError`
/// or `ItemStoreError`.
@MainActor
@Observable
public final class ItemStore {
    public let location: DataLocation
    @ObservationIgnored public let blobStore: BlobStore
    @ObservationIgnored public let preparer: ContentPreparer

    /// Increments on every change. Read it to subscribe to all store changes.
    public internal(set) var revision: Int = 0
    /// All pinboards in tab order. Kept in memory and always current.
    public internal(set) var pinboards: [Pinboard] = []
    /// True when `undoLastDeletion()` has something to restore.
    public internal(set) var canUndoDeletion = false

    @ObservationIgnored let db: Database
    @ObservationIgnored let log = Logger(subsystem: "local.ablage", category: "store")
    @ObservationIgnored var undoStack: [DeletionUndo] = []
    @ObservationIgnored var appCache: [String: AppInfo] = [:]
    @ObservationIgnored private var continuations: [UUID: AsyncStream<StoreChange>.Continuation] = [:]
    /// Clock, replaceable in tests.
    @ObservationIgnored var now: () -> Date = { Date() }
    /// Removal of deleted rows (see `scheduleSweep()`).
    @ObservationIgnored var sweepTask: Task<Void, Never>?
    @ObservationIgnored var sweepRequested = false
    /// Blob files the sweep has deleted (added to the result of `collectGarbage`).
    @ObservationIgnored var sweptBlobs = BlobStore.CollectionResult(removedFiles: 0, removedBytes: 0)
    /// Shared lock on the data dir while this store is open (`DataLocation.isInUse()`).
    @ObservationIgnored private let directoryLock: DataDirectoryLock?

    /// Maximum number of deletions kept for undo.
    static let undoLimit = 20
    /// Deletions older than this can no longer be undone; their rows and files are then removed.
    static let undoLifetime: TimeInterval = 3600
    /// Rows deleted per sweep step (one short transaction each).
    static let sweepBatchSize = 100
    /// Blob files checked and deleted per sweep step.
    static let blobRemovalBatchSize = 50
    /// Incremental vacuum starts at this many free pages (4 MB) and works in steps of `vacuumStepPages`.
    static let compactMinimumFreePages: Int64 = 1024
    static let vacuumStepPages = 256

    /// Opens (creating if needed) the store at `location` and runs migrations.
    public init(location: DataLocation) throws {
        try location.prepare()
        self.location = location
        self.directoryLock = DataDirectoryLock(location: location)
        self.blobStore = BlobStore(directory: location.blobsDirectory)
        self.preparer = ContentPreparer(blobStore: blobStore)
        self.db = try Database(url: location.databaseURL)
        try Schema.migrate(db)
        reloadPinboards()
    }

    /// Opens the store at the location resolved from the environment (`ABLAGE_DATA_DIR` or Application Support).
    public convenience init(environment: AblageEnvironment = .current) throws {
        try self.init(location: DataLocation.resolve(environment: environment))
    }

    /// Schema version after migrations.
    public var schemaVersion: Int {
        Int((try? db.scalarInt("SELECT MAX(version) FROM schema_migrations")) ?? 0)
    }

    // MARK: Change notification

    /// A new stream of changes. The stream ends when the consumer stops iterating.
    public func changes() -> AsyncStream<StoreChange> {
        let (stream, continuation) = AsyncStream<StoreChange>.makeStream(bufferingPolicy: .bufferingNewest(256))
        let id = UUID()
        continuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.continuations[id] = nil }
        }
        return stream
    }

    func notify(_ kind: StoreChange.Kind, _ ids: [ItemID] = []) {
        revision &+= 1
        let change = StoreChange(kind: kind, itemIDs: ids)
        for continuation in continuations.values { continuation.yield(change) }
    }

    /// Registers an observation dependency on `revision` for read methods.
    func observeReads() {
        _ = revision
    }

    func logError(_ error: Error, _ context: StaticString) {
        log.error("\(context, privacy: .public): \(String(describing: error), privacy: .public)")
    }
}
