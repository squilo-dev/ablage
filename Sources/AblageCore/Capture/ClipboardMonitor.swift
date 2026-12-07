import AppKit
import Observation
import os

/// Watches a pasteboard and stores every new copy in the `ItemStore` (SPEC §4).
///
/// - Polls `changeCount` every `interval` (0.25 s) on the main actor; reading happens off the main thread.
/// - Each change is read right when it is seen, while it is still on the pasteboard, even if an earlier copy is
///   still being read or stored. A slow app therefore cannot make later copies disappear or swap their content.
/// - Captures are stored one after another in the order they were seen, each with its own source app.
/// - The source app is the frontmost app at the moment the change is seen. Content from another device
///   (Universal Clipboard) has no source app. When that content expires, macOS puts the previous local copy back
///   on the pasteboard; that is not a new copy, so its item does not move to the front.
/// - Own writes (marker type `local.ablage.item-id`) only bump the referenced items.
/// - While paused, changes are consumed and not captured.
@MainActor
@Observable
public final class ClipboardMonitor {
    public let pasteboard: NSPasteboard
    @ObservationIgnored public let store: ItemStore
    @ObservationIgnored public let appResolver: AppResolver
    @ObservationIgnored public let pauseController: PauseController?
    @ObservationIgnored public var reader: PasteboardReader
    /// Where changes and content are read from: `pasteboard` (tests pass scripted sources).
    @ObservationIgnored public let source: any PasteboardSource
    public let interval: Duration

    /// Current pasteboard access state (re-checked every few seconds and on each change).
    public private(set) var accessState: PasteboardAccessState
    public private(set) var isRunning = false
    /// Time of the last stored capture (new item or de-duplicated bump).
    public private(set) var lastCaptureDate: Date?

    /// Called on the main actor after a foreign copy was stored (new or de-duplicated). Not called for own writes.
    @ObservationIgnored public var onCapture: ((InsertResult) -> Void)?
    /// Returns the source app for a new copy. Default: the frontmost application.
    @ObservationIgnored public var sourceAppProvider: () -> SourceApp? = { AppResolver.frontmostSourceApp() }

    @ObservationIgnored private var lastChangeCount: Int
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var captureChain: Task<Void, Never>?
    @ObservationIgnored private var lastAccessCheck = Date.distantPast
    /// The newest local copy, and the one that was on the pasteboard before Universal Clipboard content arrived.
    @ObservationIgnored private var lastLocalCopy: LocalCopy?
    @ObservationIgnored private var copyBeforeRemote: LocalCopy?
    @ObservationIgnored private let log = Logger(subsystem: "local.ablage", category: "capture")

    public init(
        pasteboard: NSPasteboard,
        store: ItemStore,
        appResolver: AppResolver? = nil,
        pauseController: PauseController? = nil,
        reader: PasteboardReader = PasteboardReader(),
        interval: Duration = .milliseconds(250),
        source: (any PasteboardSource)? = nil
    ) {
        let source = source ?? SystemPasteboardSource(pasteboard)
        self.pasteboard = pasteboard
        self.store = store
        self.appResolver = appResolver ?? AppResolver(store: store)
        self.pauseController = pauseController
        self.reader = reader
        self.source = source
        self.interval = interval
        self.lastChangeCount = source.changeCount
        self.accessState = PasteboardAccess.state(of: pasteboard)
    }

    /// Starts polling. The current pasteboard content is not captured unless `captureCurrent` is true.
    public func start(captureCurrent: Bool = false) {
        guard pollTask == nil else { return }
        isRunning = true
        lastChangeCount = captureCurrent ? -1 : source.changeCount
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.poll()
                try? await Task.sleep(for: self.interval)
            }
        }
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
        isRunning = false
    }

    /// Checks the pasteboard now and waits until any resulting capture is stored (tests, "capture now").
    public func checkNow() async {
        poll()
        await captureChain?.value
    }

    /// Re-reads the access state (e.g. after the user changed System Settings).
    public func refreshAccessState() {
        accessState = PasteboardAccess.state(of: pasteboard)
        lastAccessCheck = Date()
    }

    /// One user-initiated read regardless of the access state (shows the system alert in `.notDetermined`/`.ask`).
    public func captureOnce() async {
        lastChangeCount = source.changeCount
        enqueueCapture(changeCount: lastChangeCount, app: sourceAppProvider())
        await captureChain?.value
        refreshAccessState()
    }

    // MARK: Polling

    func poll() {
        let count = source.changeCount
        if Date().timeIntervalSince(lastAccessCheck) > 2 { refreshAccessState() }
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        if pauseController?.isPaused == true { return }
        refreshAccessState()
        guard accessState.allowsAutomaticCapture else { return }
        enqueueCapture(changeCount: count, app: sourceAppProvider())
    }

    /// What one change turned out to be when it was read.
    private enum Seen: Sendable {
        /// Ablage's own write of these items.
        case ownWrite([ItemID])
        case content(PasteboardReader.Outcome)
    }

    private func enqueueCapture(changeCount: Int, app: SourceApp?) {
        // Read now, while this copy is on the pasteboard; store in the order the copies were seen.
        let read = Task { [weak self] () -> Seen in
            await self?.read(changeCount) ?? .content(.empty)
        }
        let previous = captureChain
        captureChain = Task { [weak self] in
            let seen = await read.value
            await previous?.value
            await self?.store(seen, changeCount: changeCount, app: app)
        }
    }

    private func read(_ changeCount: Int) async -> Seen {
        let markerIDs = PasteboardReader.markerItemIDs(in: source, changeCount: changeCount)
        if !markerIDs.isEmpty, markerIDs.contains(where: { store.item($0) != nil }) {
            return .ownWrite(markerIDs)
        }
        return .content(await reader.read(source, expecting: changeCount))
    }

    private func store(_ seen: Seen, changeCount: Int, app: SourceApp?) async {
        switch seen {
        case .ownWrite(let ids):
            if isRestoredAfterRemote(.ownWrite(ids)) { return }
            // Own write: bump the referenced items, store nothing new.
            let bumped = (try? store.bump(ids)) ?? []
            if !bumped.isEmpty {
                lastLocalCopy = .ownWrite(ids)
            } else if source.changeCount == changeCount {
                // The items were deleted meanwhile: keep the content as a regular copy.
                await store(await reader.read(source, expecting: changeCount), app: app)
            }
        case .content(let outcome):
            await store(outcome, app: app)
        }
    }

    private func store(_ outcome: PasteboardReader.Outcome, app: SourceApp?) async {
        guard case .snapshot(var snapshot) = outcome else {
            if case .timedOut = outcome { log.notice("Copy not captured: the app did not deliver its content in time") }
            return
        }
        // A marker whose items are gone: store as a regular copy without the marker.
        snapshot.markerItemIDs = []
        guard !snapshot.isEmpty else { return }
        if snapshot.isPartial {
            log.notice("Partial capture, skipped \(snapshot.skippedTypes.count) types")
        }
        // Universal Clipboard: the copy was made on another device, not in the app that is in front here.
        let isRemote = snapshot.isRemote
        let source = isRemote ? nil : app

        do {
            let prepared = try await store.preparer.prepare(snapshot)
            let checksum = prepared.classification.checksum
            if isRemote {
                copyBeforeRemote = copyBeforeRemote ?? lastLocalCopy
            } else if isRestoredAfterRemote(.content(checksum: checksum)) {
                // Not stored: end the blob leases `insert` would have released.
                store.blobStore.release(prepared.leases)
                return
            }
            let result = try store.insert(prepared, options: InsertOptions(source: source))
            if !isRemote { lastLocalCopy = .content(checksum: checksum) }
            lastCaptureDate = Date()
            onCapture?(result)
            if let source { await appResolver.ensureInfo(for: source) }
        } catch ItemStoreError.emptyContent {
            return
        } catch {
            log.error("Capture failed: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: Universal Clipboard

    /// A local copy, as far as needed to recognise it when macOS puts it back.
    private enum LocalCopy: Equatable {
        case ownWrite([ItemID])
        case content(checksum: String)
    }

    /// True when `copy` is the local copy that was on the pasteboard before Universal Clipboard content arrived:
    /// macOS restored it after the remote content expired. Only the first local change after remote content
    /// is checked.
    private func isRestoredAfterRemote(_ copy: LocalCopy) -> Bool {
        guard let before = copyBeforeRemote else { return false }
        copyBeforeRemote = nil
        guard before == copy else { return false }
        log.info("Previous copy restored after Universal Clipboard content, not moved to the front")
        return true
    }
}
