import Foundation

/// Recognises text in image items in the background (SPEC §4, Vision, de + en, accurate) and stores it as
/// `ocr_text`, which makes it searchable at once.
///
/// `start()` works through every image whose OCR has not run (`ocr_text IS NULL`, newest first: backfill of
/// existing items) and then waits for store changes (new images, edited images). Recognition runs off the main
/// actor, one image at a time. An image without text gets `""`, an unreadable one too, so nothing loops.
@MainActor
public final class OCRService {
    public let store: ItemStore
    public private(set) var isRunning = false
    /// Images processed since `start()`.
    public private(set) var processedCount = 0
    /// True while a pass is working through the queue.
    public var isBusy: Bool { workTask != nil }

    /// The recognizer: payload, type → text. Replaceable in tests.
    var recognize: @Sendable (PayloadStorage, String, BlobStore) async -> String? = { storage, type, blobs in
        await TextRecognizer.recognize(storage: storage, type: type, blobs: blobs)
    }

    private var changeTask: Task<Void, Never>?
    private var workTask: Task<Void, Never>?
    private var needsAnotherPass = false
    private var generation = 0
    /// Items whose result could not be stored (avoids retrying them in a loop during this session).
    private var failed: Set<ItemID> = []

    static let batchSize = 4

    public init(store: ItemStore) {
        self.store = store
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        let stream = store.changes()
        changeTask = Task { [weak self] in
            for await change in stream {
                guard let self else { return }
                switch change.kind {
                case .inserted, .updated, .restored, .bulk: self.schedule()
                default: break
                }
            }
        }
        schedule()
    }

    public func stop() {
        isRunning = false
        changeTask?.cancel()
        changeTask = nil
        workTask?.cancel()
        workTask = nil
    }

    /// Waits until the queue is empty (tests).
    public func waitUntilIdle() async {
        while let task = workTask { await task.value }
    }

    private func schedule() {
        guard isRunning else { return }
        if workTask != nil {
            needsAnotherPass = true
            return
        }
        generation &+= 1
        let current = generation
        workTask = Task { [weak self] in
            await self?.drain()
            if let self, self.generation == current { self.workTask = nil }
        }
    }

    private func drain() async {
        repeat {
            needsAnotherPass = false
            while isRunning, !Task.isCancelled {
                let batch = store.itemsNeedingOCR(limit: Self.batchSize + failed.count)
                    .filter { !failed.contains($0.id) }
                    .prefix(Self.batchSize)
                if batch.isEmpty { break }
                for item in batch {
                    guard isRunning, !Task.isCancelled else { return }
                    await process(item)
                }
            }
        } while needsAnotherPass && isRunning && !Task.isCancelled
    }

    private func process(_ item: ClipItem) async {
        let text: String
        if let source = imageSource(of: item.id) {
            text = await recognize(source.storage, source.type, store.blobStore) ?? ""
        } else {
            text = ""
        }
        guard !Task.isCancelled else { return }
        // The item may have been deleted or edited while recognition ran: only store the result for the same content.
        guard let current = store.item(item.id), current.kind == .image, current.ocrText == nil,
              current.checksum == item.checksum else { return }
        do {
            try store.setOCRText(text, for: item.id)
            processedCount += 1
        } catch {
            failed.insert(item.id)
            store.logError(error, "ocr")
        }
    }

    /// The best image representation, the same choice as `ItemStore.primaryImage(of:)`, without loading the payload.
    private func imageSource(of id: ItemID) -> StoredRepresentation? {
        let reps = store.representations(of: id)
        let types = reps.map(\.type)
        let type = PasteboardTypes.preferredImageTypes.first(where: types.contains)
            ?? types.first(where: PasteboardTypes.isImageType)
        return type.flatMap { type in reps.first { $0.type == type } }
    }
}
