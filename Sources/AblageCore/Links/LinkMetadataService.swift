import Foundation
import Observation

/// Fetches page title, icon and preview image for link items (SPEC §4 "Link previews") and stores them on the item.
///
/// - New or re-copied links and links whose URL was edited are fetched `captureDelay` after the change. An edit
///   while the old URL is being fetched drops that fetch.
///   Links inserted with an old copy date (Paste import) or restored by undo wait for an on-demand fetch.
/// - Only while `preferences.linkPreviews` is on; turning it off cancels everything that is pending.
/// - Links copied while the setting was off, or pending when it was turned off, are never fetched automatically,
///   also not after turning it on again or a restart (one-time links). Only an on-demand fetch loads them.
/// - Only http(s) URLs; other links (mailto, file) are marked as done without a request.
/// - Every fetch has a timeout that holds even when the fetch ignores cancellation. A failed fetch is stored as
///   "done, nothing found" and is not retried automatically (no retry storms); `fetchIfNeeded(_:)` retries on
///   demand after `retryInterval`.
/// - At most `maxConcurrentFetches` requests run at the same time.
/// - On start, links copied during the last `recentWindow` (and since the setting was last turned on) that were
///   never fetched are caught up (e.g. the app quit before the delay ran out). Older links are only fetched on demand.
@MainActor
public final class LinkMetadataService {
    public let store: ItemStore
    public let preferences: Preferences
    public let fetcher: any LinkMetadataFetching

    /// Delay between a capture and its fetch (Paste: "a few seconds after copying").
    public var captureDelay: Duration = .seconds(3)
    /// Upper bound for one fetch including image downloads.
    public var timeout: Duration = .seconds(15)
    public var maxConcurrentFetches = 2
    /// On-demand fetches repeat an empty or failed fetch only after this many seconds.
    public var retryInterval: TimeInterval = 3600
    /// Links copied within this many seconds are caught up on start.
    public var recentWindow: TimeInterval = 24 * 3600
    public var now: () -> Date = { Date() }

    public private(set) var isRunning = false
    /// Number of fetches started (diagnostics and tests).
    public private(set) var fetchCount = 0

    private var queue: [ItemID] = []
    private var delayed: [ItemID: Task<Void, Never>] = [:]
    private var running: [ItemID: (token: Int, url: URL, task: Task<Void, Never>)] = [:]
    private var nextToken = 0
    private var changeTask: Task<Void, Never>?
    private var observedEnabled: Bool?
    /// Increments on start and stop; stale preference observations stop re-registering.
    private var generation = 0

    public init(store: ItemStore, preferences: Preferences, fetcher: any LinkMetadataFetching = LPLinkMetadataFetcher()) {
        self.store = store
        self.preferences = preferences
        self.fetcher = fetcher
    }

    /// True for URLs that may be fetched: http and https with a host.
    public nonisolated static func isFetchable(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return !(url.host() ?? "").isEmpty
    }

    /// When "Linkvorschauen laden" was last turned on (stored in the preferences' defaults). Links copied before
    /// that are not fetched automatically. Nil: the setting was never turned off and on again.
    public var linkPreviewsEnabledAt: Date? {
        get { preferences.defaults.object(forKey: Self.enabledAtKey) as? Date }
        set { preferences.defaults.set(newValue, forKey: Self.enabledAtKey) }
    }

    static let enabledAtKey = "linkPreviewsEnabledAt"

    // MARK: Lifecycle

    /// Starts watching the store for new links.
    public func start() {
        guard !isRunning else { return }
        isRunning = true
        generation += 1
        observedEnabled = nil
        let stream = store.changes()
        changeTask = Task { [weak self] in
            for await change in stream {
                self?.storeDidChange(change)
            }
        }
        observePreference()
        catchUpRecent()
    }

    public func stop() {
        isRunning = false
        generation += 1
        changeTask?.cancel()
        changeTask = nil
        cancelAll()
    }

    // MARK: Requests

    /// Fetches metadata for one item now, also when it was fetched before (URL edited, manual reload).
    public func refresh(_ id: ItemID) {
        guard isRunning, preferences.linkPreviews else { return }
        delayed.removeValue(forKey: id)?.cancel()
        enqueue(id)
    }

    /// On-demand backfill for one item (e.g. when it is shown in the preview): fetches when it was never fetched,
    /// or when an earlier fetch found nothing and is older than `retryInterval`.
    public func fetchIfNeeded(_ item: ClipItem) {
        guard isRunning, preferences.linkPreviews, needsFetch(item, onDemand: true) else { return }
        delayed.removeValue(forKey: item.id)?.cancel()
        enqueue(item.id)
    }

    /// Fetches up to `limit` links that were never fetched, newest first.
    public func backfill(limit: Int = 20) {
        guard isRunning, preferences.linkPreviews else { return }
        for item in store.itemsNeedingLinkMetadata(limit: limit) { enqueue(item.id) }
    }

    /// True while fetches are pending or running.
    public var isBusy: Bool { !queue.isEmpty || !delayed.isEmpty || !running.isEmpty }

    /// Waits until nothing is pending or running (tests).
    public func waitUntilIdle() async {
        while isBusy {
            for task in Array(delayed.values) + running.values.map(\.task) { await task.value }
            await Task.yield()
        }
    }

    // MARK: Scheduling

    func needsFetch(_ item: ClipItem, onDemand: Bool) -> Bool {
        guard item.kind == .link else { return false }
        guard let fetchedAt = item.linkFetchedAt else { return true }
        guard onDemand else { return false }
        let foundNothing = item.linkTitle == nil && item.linkIconRef == nil && item.linkImageRef == nil
        return foundNothing && now().timeIntervalSince(fetchedAt) >= retryInterval
            && item.url.map(Self.isFetchable) == true
    }

    /// Links copied before this date are only fetched on demand: older than `recentWindow`, or copied before the
    /// setting was last turned on.
    private func automaticCutoff() -> Date {
        let recent = now().addingTimeInterval(-recentWindow)
        guard let enabledAt = linkPreviewsEnabledAt else { return recent }
        return max(recent, enabledAt)
    }

    private func storeDidChange(_ change: StoreChange) {
        guard isRunning, preferences.linkPreviews else { return }
        switch change.kind {
        case .inserted, .bumped, .restored:
            // Old links that arrive here (Paste import, undo of a delete) wait for an on-demand fetch, like on start.
            let cutoff = automaticCutoff()
            for item in store.items(change.itemIDs)
            where item.lastCopiedAt >= cutoff && needsFetch(item, onDemand: false) {
                schedule(item.id, after: captureDelay)
            }
        case .updated:
            var freedSlot = false
            for item in store.items(change.itemIDs) where needsFetch(item, onDemand: false) {
                // The URL was edited while the old one is being fetched: drop that fetch, fetch the new URL.
                if let run = running[item.id], run.url != item.url {
                    run.task.cancel()
                    running[item.id] = nil
                    freedSlot = true
                }
                schedule(item.id, after: captureDelay)
            }
            if freedSlot { pump() }
        default:
            break
        }
    }

    private func catchUpRecent() {
        guard isRunning, preferences.linkPreviews else { return }
        let cutoff = automaticCutoff()
        for item in store.itemsNeedingLinkMetadata(limit: 20) where item.lastCopiedAt >= cutoff {
            schedule(item.id, after: captureDelay)
        }
    }

    private func schedule(_ id: ItemID, after delay: Duration) {
        guard delayed[id] == nil, running[id] == nil, !queue.contains(id) else { return }
        delayed[id] = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.delayed[id] = nil
            self.enqueue(id)
        }
    }

    private func enqueue(_ id: ItemID) {
        guard running[id] == nil, !queue.contains(id) else { return }
        queue.append(id)
        pump()
    }

    private func pump() {
        while isRunning, running.count < maxConcurrentFetches, !queue.isEmpty {
            let id = queue.removeFirst()
            guard preferences.linkPreviews, let item = store.item(id), item.kind == .link else { continue }
            guard let url = item.url, Self.isFetchable(url) else {
                // mailto, file and other schemes: never fetched, marked as done so they leave the work queue.
                if item.linkFetchedAt == nil { try? store.setLinkMetadata(for: id, title: nil, iconData: nil, imageData: nil) }
                continue
            }
            fetchCount += 1
            nextToken += 1
            let token = nextToken
            let fetcher = fetcher
            let timeout = timeout
            let task = Task { [weak self] in
                let result = await Self.fetch(url, with: fetcher, timeout: timeout)
                self?.finish(id, token: token, url: url, result: result)
            }
            running[id] = (token, url, task)
        }
    }

    private func finish(_ id: ItemID, token: Int, url: URL, result: LinkMetadata?) {
        // A cancelled run (setting turned off, stop) was already removed; a newer run may own the slot.
        guard running[id]?.token == token else { return }
        running[id] = nil
        defer { pump() }
        guard isRunning, preferences.linkPreviews else { return }
        // The URL was edited while fetching: the edit's store change schedules a fetch of the new URL.
        guard let item = store.item(id), item.url == url else { return }
        try? store.setLinkMetadata(for: id, title: result?.title, iconData: result?.iconData, imageData: result?.imageData)
    }

    /// Runs one fetch with a timeout. Nil when it failed, timed out or the caller was cancelled.
    ///
    /// The fetch and the timer race in unstructured tasks; the loser is cancelled but not awaited, so a fetch that
    /// ignores cancellation (a stalled system callback) cannot hold the caller or a fetch slot past the timeout.
    nonisolated static func fetch(_ url: URL, with fetcher: any LinkMetadataFetching, timeout: Duration) async -> LinkMetadata? {
        let (results, continuation) = AsyncStream<LinkMetadata?>.makeStream()
        let work = Task {
            continuation.yield(try? await fetcher.fetch(url))
            continuation.finish()
        }
        let timer = Task {
            try? await Task.sleep(for: timeout)
            continuation.yield(nil)
            continuation.finish()
        }
        defer {
            work.cancel()
            timer.cancel()
        }
        // Ends with nil when the calling task is cancelled.
        for await result in results { return result }
        return nil
    }

    private func cancelAll() {
        for task in delayed.values { task.cancel() }
        for entry in running.values { entry.task.cancel() }
        delayed.removeAll()
        running.removeAll()
        queue.removeAll()
    }

    // MARK: Preference

    /// Turning link previews off cancels pending work. Turning them on records the moment: only links copied from
    /// then on are fetched automatically.
    private func observePreference() {
        guard isRunning else { return }
        let generation = generation
        let enabled = withObservationTracking {
            preferences.linkPreviews
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == generation else { return }
                self.observePreference()
            }
        }
        defer { observedEnabled = enabled }
        guard let previous = observedEnabled, previous != enabled else { return }
        if enabled { linkPreviewsEnabledAt = now() } else { cancelAll() }
    }
}
