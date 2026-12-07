import Foundation
import os

/// Applies "Verlauf behalten" on launch and periodically, then collects unreferenced blobs.
@MainActor
public final class RetentionService {
    public let store: ItemStore
    public let preferences: Preferences
    public let interval: Duration
    private var task: Task<Void, Never>?
    private let log = Logger(subsystem: "local.ablage", category: "retention")

    public init(store: ItemStore, preferences: Preferences, interval: Duration = .seconds(3600)) {
        self.store = store
        self.preferences = preferences
        self.interval = interval
    }

    /// Purges now, then every `interval`.
    public func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.runOnce()
                try? await Task.sleep(for: self.interval)
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
    }

    /// Applies the retention period once and collects garbage. Returns the purge result.
    @discardableResult
    public func runOnce(now: Date = Date()) async -> PurgeResult {
        var result = PurgeResult(deleted: 0, removedFromHistory: 0)
        if let cutoff = preferences.retention.cutoff(from: now) {
            do {
                result = try store.purgeHistory(olderThan: cutoff)
            } catch {
                log.error("Retention failed: \(String(describing: error), privacy: .public)")
            }
        }
        await store.collectGarbage()
        return result
    }

    /// Items that a switch to `period` would remove from the history (for the confirmation dialog).
    public func itemsAffected(by period: RetentionPeriod, now: Date = Date()) -> Int {
        guard let cutoff = period.cutoff(from: now) else { return 0 }
        return store.historyCount(olderThan: cutoff)
    }
}
