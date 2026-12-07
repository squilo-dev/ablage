import Foundation
import Synchronization

/// One read of one pasteboard generation (see `PasteboardReader`).
///
/// A worker on a GCD thread loads the types in `PasteboardReadPlan` order. A supervisor checks every 20 ms:
/// - content phase: wait while the pasteboard keeps the copy, at most `contentTimeout`;
/// - secondary phase: at most `timeout` in total; a type that takes longer than `typeTimeout` is skipped and a
///   fresh worker goes on with the next type (the stuck one cannot be cancelled and is left to finish);
/// - the pasteboard changed: nothing more can be loaded, return what is there.
final class PasteboardReadSession: Sendable {
    typealias Outcome = PasteboardReader.Outcome

    /// Stuck workers left behind per read before the rest is given up.
    static let maxStalls = 3
    private static let tick = DispatchTimeInterval.milliseconds(20)

    private enum Finish { case normal, deadline, changed }

    private struct Running {
        var worker: Int
        var index: Int
        var since: ContinuousClock.Instant
    }

    private struct State {
        var generation: PasteboardGeneration?
        var plan = PasteboardReadPlan(itemTypes: [])
        var next = 0
        var activeWorker = 0
        var running: Running?
        /// When the last content request returned (start of the secondary phase).
        var contentDone: ContinuousClock.Instant?
        var stalls = 0
        /// Per item: type position → data.
        var loaded: [[Int: Data]] = []
        /// Indices of requests that returned (with or without data).
        var returned = Set<Int>()
        /// Types left out because of the size limits.
        var oversized: [String] = []
        var total = 0
        var completed = false
        var continuation: CheckedContinuation<Outcome, Never>?
    }

    private let source: any PasteboardSource
    private let limits: PasteboardReader
    private let expectedChangeCount: Int?
    private let start = ContinuousClock.now
    private let state = Mutex(State())

    init(source: any PasteboardSource, limits: PasteboardReader, expectedChangeCount: Int?) {
        self.source = source
        self.limits = limits
        self.expectedChangeCount = expectedChangeCount
    }

    func begin(_ continuation: CheckedContinuation<Outcome, Never>) {
        state.withLock { $0.continuation = continuation }
        spawn(worker: 0)
        scheduleCheck()
    }

    // MARK: Workers

    private func spawn(worker id: Int) {
        DispatchQueue.global(qos: .userInitiated).async { self.work(worker: id) }
    }

    private func work(worker id: Int) {
        if id == 0, !open() { return }
        while case let (index, request, generation)? = claim(worker: id) {
            let data = generation.data(item: request.item, type: request.type)
            store(data, for: index, request)
        }
    }

    /// Takes the item list of the current generation and plans the reads. False when there is nothing to read.
    private func open() -> Bool {
        guard let generation = source.currentGeneration() else {
            complete(with: .empty)
            return false
        }
        if let expectedChangeCount, generation.changeCount != expectedChangeCount {
            // The copy that was seen is already gone; the newer one has its own read.
            complete(with: .changedDuringRead)
            return false
        }
        let plan = PasteboardReadPlan(itemTypes: generation.itemTypes)
        state.withLock { s in
            s.generation = generation
            s.plan = plan
            s.loaded = Array(repeating: [:], count: generation.itemTypes.count)
        }
        return true
    }

    private func claim(worker id: Int) -> (Int, PasteboardReadPlan.Request, PasteboardGeneration)? {
        let now = ContinuousClock.now
        var planDone: PasteboardGeneration?
        let claimed: (Int, PasteboardReadPlan.Request, PasteboardGeneration)? = state.withLock { s in
            guard !s.completed, s.activeWorker == id, let generation = s.generation else { return nil }
            if s.running?.worker == id { s.running = nil }
            if s.next >= s.plan.contentCount, s.contentDone == nil { s.contentDone = now }
            guard s.next < s.plan.requests.count else {
                planDone = generation
                return nil
            }
            let index = s.next
            s.next += 1
            s.running = Running(worker: id, index: index, since: now)
            return (index, s.plan.requests[index], generation)
        }
        if let planDone {
            finish(source.changeCount == planDone.changeCount ? .normal : .changed)
        }
        return claimed
    }

    private func store(_ data: Data?, for index: Int, _ request: PasteboardReadPlan.Request) {
        state.withLock { s in
            guard !s.completed else { return }
            s.returned.insert(index)
            guard let data else { return }
            if data.count > limits.maxRepresentationBytes || s.total + data.count > limits.maxTotalBytes {
                s.oversized.append(request.type)
                return
            }
            s.total += data.count
            s.loaded[request.item][request.position] = data
        }
    }

    // MARK: Supervisor

    private func scheduleCheck() {
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + Self.tick) {
            if self.check() { self.scheduleCheck() }
        }
    }

    private enum Action { case none, stop, finish(Finish), spawn(Int) }

    /// Enforces the time limits. Returns false when the read is over.
    private func check() -> Bool {
        let now = ContinuousClock.now
        let changeCount = source.changeCount
        let action: Action = state.withLock { s in
            if s.completed { return .stop }
            guard let generation = s.generation else {
                return now - start > limits.contentTimeout ? .finish(.deadline) : .none
            }
            if changeCount != generation.changeCount { return .finish(.changed) }
            guard let contentDone = s.contentDone else {
                return now - start > limits.contentTimeout ? .finish(.deadline) : .none
            }
            if now - contentDone > limits.timeout { return .finish(.deadline) }
            if let running = s.running, running.worker == s.activeWorker, now - running.since > limits.typeTimeout {
                guard s.stalls < Self.maxStalls else { return .finish(.deadline) }
                s.stalls += 1
                s.activeWorker += 1
                s.running = nil
                return .spawn(s.activeWorker)
            }
            return .none
        }
        switch action {
        case .none: return true
        case .stop: return false
        case .finish(let reason):
            finish(reason)
            return false
        case .spawn(let id):
            spawn(worker: id)
            return true
        }
    }

    // MARK: Completion

    private func finish(_ reason: Finish) {
        let resume: (CheckedContinuation<Outcome, Never>, Outcome)? = state.withLock { s in
            guard !s.completed, let continuation = s.continuation else { return nil }
            s.completed = true
            s.continuation = nil
            return (continuation, Self.outcome(s, reason: reason))
        }
        resume.map { $0.0.resume(returning: $0.1) }
    }

    private func complete(with outcome: Outcome) {
        let continuation: CheckedContinuation<Outcome, Never>? = state.withLock { s in
            guard !s.completed else { return nil }
            s.completed = true
            defer { s.continuation = nil }
            return s.continuation
        }
        continuation?.resume(returning: outcome)
    }

    private static func outcome(_ s: State, reason: Finish) -> Outcome {
        guard let generation = s.generation else {
            return reason == .changed ? .changedDuringRead : .timedOut
        }
        var items: [PasteboardSnapshot.Item] = []
        var markerIDs: [ItemID] = []
        for (index, types) in generation.itemTypes.enumerated() {
            var reps: [PasteboardSnapshot.Representation] = []
            for (position, type) in types.enumerated() {
                guard let data = s.loaded[index][position] else { continue }
                if type == PasteboardTypes.marker {
                    if markerIDs.isEmpty, let string = String(data: data, encoding: .utf8) {
                        markerIDs = PasteboardReader.parseMarker(string)
                    }
                    continue
                }
                reps.append(.init(type: type, data: data))
            }
            if !reps.isEmpty { items.append(.init(representations: reps)) }
        }
        let unread = s.plan.requests.indices.filter { !s.returned.contains($0) }.map { s.plan.requests[$0].type }
        guard !items.isEmpty || !markerIDs.isEmpty else {
            switch reason {
            case .changed: return .changedDuringRead
            case .deadline: return .timedOut
            case .normal: return .empty
            }
        }
        let skipped = s.oversized + unread
        return .snapshot(PasteboardSnapshot(
            items: items,
            changeCount: generation.changeCount,
            isPartial: !skipped.isEmpty || reason == .changed,
            skippedTypes: skipped,
            markerItemIDs: markerIDs,
            isRemote: generation.itemTypes.contains { $0.contains(PasteboardTypes.remoteClipboard) }
        ))
    }
}
