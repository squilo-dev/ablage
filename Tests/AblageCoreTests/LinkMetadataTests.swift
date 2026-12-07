import Foundation
import Testing
@testable import AblageCore

/// Stub for `LinkMetadataFetching`: no network. Records calls and the highest number of parallel fetches.
actor StubLinkFetcher: LinkMetadataFetching {
    enum Behaviour: Sendable {
        case success(LinkMetadata)
        case failure
        /// Never answers (until cancelled).
        case hang
        /// Works for the given time and ignores cancellation (like a stalled system callback).
        case stubborn(Duration)
    }

    var behaviour: Behaviour
    var latency: Duration
    private(set) var calls: [URL] = []
    private(set) var cancellations = 0
    private(set) var maxParallel = 0
    private var parallel = 0

    init(_ behaviour: Behaviour, latency: Duration = .milliseconds(5)) {
        self.behaviour = behaviour
        self.latency = latency
    }

    func set(_ behaviour: Behaviour) { self.behaviour = behaviour }

    func fetch(_ url: URL) async throws -> LinkMetadata {
        calls.append(url)
        parallel += 1
        maxParallel = max(maxParallel, parallel)
        defer { parallel -= 1 }
        do {
            switch behaviour {
            case .hang:
                try await Task.sleep(for: .seconds(60))
                throw CancellationError()
            case .stubborn(let duration):
                let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { continuation.resume() }
                }
                return LinkMetadata(title: "Zu spät")
            case .failure:
                try await Task.sleep(for: latency)
                throw URLError(.notConnectedToInternet)
            case .success(let metadata):
                try await Task.sleep(for: latency)
                return metadata
            }
        } catch is CancellationError {
            cancellations += 1
            throw CancellationError()
        }
    }
}

@Suite("Link metadata")
@MainActor
struct LinkMetadataTests {
    private struct Setup {
        let store: ItemStore
        let preferences: Preferences
        let service: LinkMetadataService
        let fetcher: StubLinkFetcher
        let dirs: [TempDir]
    }

    private func makeService(_ behaviour: StubLinkFetcher.Behaviour, enabled: Bool = true,
                             latency: Duration = .milliseconds(5)) throws -> Setup {
        let (store, storeDir) = try makeStore()
        let (defaults, defaultsDir) = makeDefaults()
        let preferences = Preferences(defaults: defaults)
        preferences.linkPreviews = enabled
        let fetcher = StubLinkFetcher(behaviour, latency: latency)
        let service = LinkMetadataService(store: store, preferences: preferences, fetcher: fetcher)
        service.captureDelay = .milliseconds(20)
        service.timeout = .seconds(5)
        return Setup(store: store, preferences: preferences, service: service, fetcher: fetcher, dirs: [storeDir, defaultsDir])
    }

    @discardableResult
    private func insertLink(_ string: String, into store: ItemStore) async throws -> ItemID {
        try await store.insert(SnapshotBuilder.link(URL(string: string)!), options: InsertOptions(source: nil)).item.id
    }

    /// Polls until `condition` holds or `timeout` passes.
    private func eventually(timeout: Duration = TestTiming.limit(.seconds(3)), _ condition: @MainActor () async -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }

    private static let sample = LinkMetadata(
        title: "Beispielseite",
        iconData: makePNG(width: 32, height: 32, red: 0, green: 0.4, blue: 1),
        imageData: makePNG(width: 300, height: 160, red: 1, green: 0.5, blue: 0)
    )

    @Test func fetchesNewLinkAfterDelayAndStoresMetadata() async throws {
        let setup = try makeService(.success(Self.sample))
        setup.service.start()
        defer { setup.service.stop() }
        let id = try await insertLink("https://example.com/artikel", into: setup.store)

        #expect(await eventually { setup.store.item(id)?.linkFetchedAt != nil })
        let item = try #require(setup.store.item(id))
        #expect(item.linkTitle == "Beispielseite")
        #expect(item.linkIconRef != nil)
        #expect(item.linkImageRef != nil)
        #expect(await setup.fetcher.calls == [URL(string: "https://example.com/artikel")!])

        // Metadata stored once; later store changes do not fetch again.
        try setup.store.setTitle("Umbenannt", for: id)
        try await Task.sleep(for: .milliseconds(80))
        await setup.service.waitUntilIdle()
        #expect(await setup.fetcher.calls.count == 1)
        _ = setup.dirs
    }

    @Test func doesNothingWhileLinkPreviewsAreOff() async throws {
        let setup = try makeService(.success(Self.sample), enabled: false)
        setup.service.start()
        defer { setup.service.stop() }
        let id = try await insertLink("https://example.com/aus", into: setup.store)
        try await Task.sleep(for: .milliseconds(100))
        await setup.service.waitUntilIdle()
        #expect(await setup.fetcher.calls.isEmpty)
        #expect(setup.store.item(id)?.linkFetchedAt == nil)

        // Turning the setting on does not load links copied while it was off (one-time links), not even
        // after a restart. Links copied from now on are loaded.
        setup.preferences.linkPreviews = true
        try await Task.sleep(for: .milliseconds(100))
        await setup.service.waitUntilIdle()
        setup.service.stop()
        setup.service.start()
        try await Task.sleep(for: .milliseconds(100))
        await setup.service.waitUntilIdle()
        #expect(await setup.fetcher.calls.isEmpty)
        #expect(setup.store.item(id)?.linkFetchedAt == nil)

        let later = try await insertLink("https://example.com/an", into: setup.store)
        #expect(await eventually { setup.store.item(later)?.linkTitle == "Beispielseite" })
        #expect(await setup.fetcher.calls == [URL(string: "https://example.com/an")!])

        // Showing it in the preview still loads it on demand.
        setup.service.fetchIfNeeded(try #require(setup.store.item(id)))
        #expect(await eventually { setup.store.item(id)?.linkTitle == "Beispielseite" })
        _ = setup.dirs
    }

    @Test func linksPendingWhenTurnedOffAreNotLoadedWhenTurnedOnAgain() async throws {
        let setup = try makeService(.success(Self.sample))
        setup.service.captureDelay = .milliseconds(150)
        setup.service.start()
        defer { setup.service.stop() }
        let id = try await insertLink("https://example.com/einmal", into: setup.store)
        try await Task.sleep(for: .milliseconds(20))
        setup.preferences.linkPreviews = false
        try await Task.sleep(for: .milliseconds(20))
        setup.preferences.linkPreviews = true
        try await Task.sleep(for: .milliseconds(300))
        await setup.service.waitUntilIdle()
        #expect(await setup.fetcher.calls.isEmpty)
        #expect(setup.store.item(id)?.linkFetchedAt == nil)
        _ = setup.dirs
    }

    @Test func urlEditedWhileFetchingIsFetchedAgain() async throws {
        let setup = try makeService(.success(LinkMetadata(title: "Tippfehler")), latency: .milliseconds(300))
        setup.service.start()
        defer { setup.service.stop() }
        let id = try await insertLink("https://example.com/tippfehler", into: setup.store)
        #expect(await eventually { await setup.fetcher.calls.count == 1 })

        await setup.fetcher.set(.success(LinkMetadata(title: "Richtig")))
        try await setup.store.replaceContent(of: id, with: SnapshotBuilder.link(URL(string: "https://example.com/richtig")!))
        #expect(await eventually { setup.store.item(id)?.linkTitle == "Richtig" })
        #expect(await setup.fetcher.calls.last == URL(string: "https://example.com/richtig")!)
        await setup.service.waitUntilIdle()
        #expect(setup.store.item(id)?.linkTitle == "Richtig", "the result for the old URL is dropped")
        _ = setup.dirs
    }

    @Test func timeoutHoldsWhenTheFetchIgnoresCancellation() async throws {
        let fetcher = StubLinkFetcher(.stubborn(TestTiming.limit(.seconds(5))))
        // Measured off the main actor, so a busy main actor in parallel tests does not count.
        let (result, elapsed) = await Task.detached {
            let clock = ContinuousClock()
            let start = clock.now
            let result = await LinkMetadataService.fetch(URL(string: "https://example.com/stur")!, with: fetcher,
                                                         timeout: .milliseconds(200))
            return (result, clock.now - start)
        }.value
        #expect(result == nil)
        #expect(elapsed < TestTiming.limit(.seconds(3)), "returned after \(elapsed), the fetch alone takes longer")

        // Cancelling the caller (setting turned off, URL edited) also ends it at once, long before the timeout.
        let cancelled = Task.detached {
            let clock = ContinuousClock()
            let start = clock.now
            let result = await LinkMetadataService.fetch(URL(string: "https://example.com/stur")!, with: fetcher,
                                                         timeout: .seconds(60))
            return (result, clock.now - start)
        }
        try await Task.sleep(for: .milliseconds(100))
        cancelled.cancel()
        let (cancelledResult, cancelledElapsed) = await cancelled.value
        #expect(cancelledResult == nil)
        #expect(cancelledElapsed < TestTiming.limit(.seconds(3)), "returned after \(cancelledElapsed)")
    }

    @Test func stalledImageLoadEndsOnCancellation() async throws {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: "public.png", visibility: .all) { _ in
            Progress(totalUnitCount: 1) // never completes
        }
        let task = Task { await LPLinkMetadataFetcher.imageData(from: provider) }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        let done = Flag()
        Task { _ = await task.value; done.set() }
        #expect(await eventually(timeout: TestTiming.limit(.seconds(2))) { done.isSet })

        // A provider that answers on a background queue still delivers its data.
        let png = makePNG(width: 8, height: 8)
        let answering = NSItemProvider()
        answering.registerDataRepresentation(forTypeIdentifier: "public.png", visibility: .all) { completion in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { completion(png, nil) }
            return nil
        }
        #expect(await LPLinkMetadataFetcher.imageData(from: answering) == png)
    }

    @Test func turningOffCancelsPendingFetches() async throws {
        let setup = try makeService(.hang)
        setup.service.start()
        defer { setup.service.stop() }
        let id = try await insertLink("https://example.com/langsam", into: setup.store)
        #expect(await eventually { await setup.fetcher.calls.count == 1 })
        setup.preferences.linkPreviews = false
        #expect(await eventually { await setup.fetcher.cancellations == 1 })
        await setup.service.waitUntilIdle()
        #expect(setup.store.item(id)?.linkFetchedAt == nil)
        _ = setup.dirs
    }

    @Test func neverFetchesMailtoOrFileLinks() async throws {
        let setup = try makeService(.success(Self.sample))
        setup.service.start()
        defer { setup.service.stop() }
        let mail = try await insertLink("mailto:jana@example.com", into: setup.store)
        #expect(await eventually { setup.store.item(mail)?.linkFetchedAt != nil })
        #expect(setup.store.item(mail)?.linkTitle == nil)
        #expect(await setup.fetcher.calls.isEmpty)
        #expect(!LinkMetadataService.isFetchable(URL(string: "file:///Users/test/Dokument.pdf")!))
        #expect(!LinkMetadataService.isFetchable(URL(string: "mailto:a@b.de")!))
        #expect(!LinkMetadataService.isFetchable(URL(string: "https://")!))
        #expect(LinkMetadataService.isFetchable(URL(string: "HTTPS://example.com")!))
        _ = setup.dirs
    }

    @Test func failureIsStoredOnceWithoutRetries() async throws {
        let setup = try makeService(.failure)
        setup.service.start()
        defer { setup.service.stop() }
        let id = try await insertLink("https://example.com/offline", into: setup.store)
        #expect(await eventually { setup.store.item(id)?.linkFetchedAt != nil })
        let item = try #require(setup.store.item(id))
        #expect(item.linkTitle == nil && item.linkIconRef == nil)

        // More changes to the item and a backfill do not trigger another request.
        try setup.store.setTitle("Neu", for: id)
        setup.service.backfill()
        setup.service.fetchIfNeeded(item)
        try await Task.sleep(for: .milliseconds(80))
        await setup.service.waitUntilIdle()
        #expect(await setup.fetcher.calls.count == 1)

        // On demand after the retry interval it is tried once more.
        setup.service.now = { Date().addingTimeInterval(2 * 3600) }
        await setup.fetcher.set(.success(Self.sample))
        setup.service.fetchIfNeeded(try #require(setup.store.item(id)))
        #expect(await eventually { setup.store.item(id)?.linkTitle == "Beispielseite" })
        #expect(await setup.fetcher.calls.count == 2)
        _ = setup.dirs
    }

    @Test func timeoutMarksTheFetchAsDone() async throws {
        let setup = try makeService(.hang)
        setup.service.timeout = .milliseconds(60)
        setup.service.start()
        defer { setup.service.stop() }
        let id = try await insertLink("https://example.com/haengt", into: setup.store)
        #expect(await eventually { setup.store.item(id)?.linkFetchedAt != nil })
        #expect(await eventually { await setup.fetcher.cancellations == 1 })
        #expect(await setup.fetcher.calls.count == 1)
        _ = setup.dirs
    }

    @Test func limitsParallelFetches() async throws {
        let setup = try makeService(.success(Self.sample), latency: .milliseconds(40))
        setup.service.maxConcurrentFetches = 2
        setup.service.start()
        defer { setup.service.stop() }
        var ids: [ItemID] = []
        for index in 0..<5 { ids.append(try await insertLink("https://example.com/\(index)", into: setup.store)) }
        #expect(await eventually { ids.allSatisfy { setup.store.item($0)?.linkFetchedAt != nil } })
        #expect(await setup.fetcher.calls.count == 5)
        #expect(await setup.fetcher.maxParallel <= 2)
        _ = setup.dirs
    }

    @Test func refreshFetchesAgainAndEditedURLsAreRefetched() async throws {
        let setup = try makeService(.success(Self.sample))
        setup.service.start()
        defer { setup.service.stop() }
        let id = try await insertLink("https://example.com/alt", into: setup.store)
        #expect(await eventually { setup.store.item(id)?.linkFetchedAt != nil })

        await setup.fetcher.set(.success(LinkMetadata(title: "Neu geladen")))
        setup.service.refresh(id)
        #expect(await eventually { setup.store.item(id)?.linkTitle == "Neu geladen" })

        // Editing the URL resets the metadata; the service fetches the new URL.
        await setup.fetcher.set(.success(LinkMetadata(title: "Neue Adresse")))
        try await setup.store.replaceContent(of: id, with: SnapshotBuilder.link(URL(string: "https://example.org/neu")!))
        #expect(await eventually { setup.store.item(id)?.linkTitle == "Neue Adresse" })
        #expect(await setup.fetcher.calls.last == URL(string: "https://example.org/neu")!)
        #expect(await setup.fetcher.calls.count == 3)
        _ = setup.dirs
    }

    @Test func startCatchesUpOnlyRecentLinks() async throws {
        let setup = try makeService(.success(Self.sample))
        let old = Date().addingTimeInterval(-3 * 24 * 3600)
        let oldID = try await setup.store.insert(
            SnapshotBuilder.link(URL(string: "https://example.com/alt")!),
            options: InsertOptions(source: nil, createdAt: old, lastCopiedAt: old)
        ).item.id
        let recentID = try await insertLink("https://example.com/neu", into: setup.store)
        setup.service.start()
        defer { setup.service.stop() }
        #expect(await eventually { setup.store.item(recentID)?.linkFetchedAt != nil })
        await setup.service.waitUntilIdle()
        #expect(setup.store.item(oldID)?.linkFetchedAt == nil)
        #expect(await setup.fetcher.calls == [URL(string: "https://example.com/neu")!])

        // Old links are fetched on demand.
        setup.service.fetchIfNeeded(try #require(setup.store.item(oldID)))
        #expect(await eventually { setup.store.item(oldID)?.linkTitle == "Beispielseite" })
        _ = setup.dirs
    }

    @Test func importedOldLinksWaitForOnDemandFetch() async throws {
        let setup = try makeService(.success(Self.sample))
        setup.service.start()
        defer { setup.service.stop() }
        // Like the Paste import: inserted while running, with the copy date from Paste.
        let old = Date().addingTimeInterval(-30 * 24 * 3600)
        let oldID = try await setup.store.insert(
            SnapshotBuilder.link(URL(string: "https://example.com/importiert")!),
            options: InsertOptions(source: nil, createdAt: old, lastCopiedAt: old, importSourceID: "PASTE-1")
        ).item.id
        let newID = try await insertLink("https://example.com/kopiert", into: setup.store)
        #expect(await eventually { setup.store.item(newID)?.linkFetchedAt != nil })
        await setup.service.waitUntilIdle()
        #expect(setup.store.item(oldID)?.linkFetchedAt == nil)
        #expect(await setup.fetcher.calls == [URL(string: "https://example.com/kopiert")!])

        // Copying the old link again makes it recent: it is fetched like a new copy.
        _ = try await insertLink("https://example.com/importiert", into: setup.store)
        #expect(await eventually { setup.store.item(oldID)?.linkFetchedAt != nil })
        _ = setup.dirs
    }

    @Test func stopCancelsDelayedFetches() async throws {
        let setup = try makeService(.success(Self.sample))
        setup.service.captureDelay = .milliseconds(200)
        setup.service.start()
        let id = try await insertLink("https://example.com/spaeter", into: setup.store)
        try await Task.sleep(for: .milliseconds(30))
        setup.service.stop()
        try await Task.sleep(for: .milliseconds(300))
        #expect(await setup.fetcher.calls.isEmpty)
        #expect(setup.store.item(id)?.linkFetchedAt == nil)
        #expect(!setup.service.isBusy)
        _ = setup.dirs
    }

    @Test func imagesAreDownscaledForStorage() throws {
        let big = makePNG(width: 3000, height: 1500, red: 0.2, green: 0.6, blue: 0.3)
        let stored = try #require(LinkImageProcessing.image(from: big))
        let size = try #require(ImageProcessing.pixelSize(of: stored, type: PasteboardTypes.jpeg))
        #expect(size.width == 1200 && size.height == 600)

        let icon = try #require(LinkImageProcessing.icon(from: makePNG(width: 512, height: 512)))
        let iconSize = try #require(ImageProcessing.pixelSize(of: icon, type: PasteboardTypes.png))
        #expect(iconSize.width == 128)

        // Small images keep their size; garbage is rejected.
        let small = try #require(LinkImageProcessing.icon(from: makePNG(width: 16, height: 16)))
        #expect(ImageProcessing.pixelSize(of: small, type: PasteboardTypes.png)?.width == 16)
        #expect(LinkImageProcessing.image(from: Data("kein Bild".utf8)) == nil)
    }
}

/// Manual check against a real public URL. Runs only with `ABLAGE_NETWORK_TEST=1`.
@Suite("Link metadata (network)", .enabled(if: ProcessInfo.processInfo.environment["ABLAGE_NETWORK_TEST"] == "1"))
struct LinkMetadataNetworkTests {
    @Test func fetchesARealPage() async throws {
        let metadata = try await LPLinkMetadataFetcher().fetch(URL(string: "https://www.apple.com/de/")!)
        print("Titel: \(metadata.title ?? "–"), Icon: \(metadata.iconData?.count ?? 0) B, Bild: \(metadata.imageData?.count ?? 0) B")
        #expect(metadata.title?.isEmpty == false)
    }
}

@MainActor
private final class Flag {
    private(set) var isSet = false
    func set() { isSet = true }
}
