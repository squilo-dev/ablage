import Foundation

/// Classified content with payloads already written to the blob store, ready for `ItemStore.insert`.
public struct PreparedContent: Hashable, Sendable {
    public var classification: Classification
    public var representations: [StoredRepresentation]
    public var thumbnailRef: BlobRef?
    public var imageSize: PixelSize?
    public var byteSize: Int
    /// Blob leases taken while writing (one entry per write). `ItemStore.insert` and `replaceContent` release
    /// them after committing; until then the files cannot be deleted. Merge the leases of a discarded
    /// preparation into the one that is inserted.
    public var leases: [BlobRef] = []
}

public enum ItemStoreError: Error, Equatable, Sendable, CustomStringConvertible {
    case emptyContent
    case itemNotFound(ItemID)
    case pinboardNotFound(PinboardID)

    public var description: String {
        switch self {
        case .emptyContent: "Kein Inhalt"
        case .itemNotFound(let id): "Eintrag \(id) nicht gefunden"
        case .pinboardNotFound(let id): "Pinboard \(id) nicht gefunden"
        }
    }
}

/// Turns a snapshot into `PreparedContent`: classification, blob writes, thumbnail.
/// The expensive part of a capture; `prepare(_:)` always runs off the main actor.
public struct ContentPreparer: Sendable {
    public let blobStore: BlobStore

    public init(blobStore: BlobStore) {
        self.blobStore = blobStore
    }

    @concurrent
    public func prepare(_ snapshot: PasteboardSnapshot) async throws -> PreparedContent {
        try prepareNow(snapshot)
    }

    /// Synchronous variant for code that is already off the main thread.
    public func prepareNow(_ snapshot: PasteboardSnapshot) throws -> PreparedContent {
        let cleaned = Self.withoutMarker(snapshot)
        guard !cleaned.isEmpty else { throw ItemStoreError.emptyContent }

        let classification = ContentClassifier.classify(cleaned)
        var representations: [StoredRepresentation] = []
        var leases: [BlobRef] = []
        var byteSize = 0
        do {
            for (itemIndex, item) in cleaned.items.enumerated() {
                for (position, rep) in item.representations.enumerated() {
                    let storage = try blobStore.store(rep.data, lease: true)
                    if case .blob(let ref) = storage { leases.append(ref) }
                    representations.append(StoredRepresentation(
                        itemIndex: itemIndex, position: position, type: rep.type, size: rep.data.count, storage: storage
                    ))
                    byteSize += rep.data.count
                }
            }

            var thumbnailRef: BlobRef?
            var imageSize: PixelSize?
            if classification.kind == .image, let type = classification.imageType,
               let data = cleaned.firstData(for: type) {
                if let thumbnail = ImageProcessing.thumbnail(of: data, type: type) {
                    let ref = try blobStore.write(thumbnail.png, lease: true)
                    leases.append(ref)
                    thumbnailRef = ref
                    imageSize = thumbnail.originalSize
                } else {
                    imageSize = ImageProcessing.pixelSize(of: data, type: type)
                }
            }

            return PreparedContent(
                classification: classification,
                representations: representations,
                thumbnailRef: thumbnailRef,
                imageSize: imageSize,
                byteSize: byteSize,
                leases: leases
            )
        } catch {
            blobStore.release(leases)
            throw error
        }
    }

    /// Drops the own-write marker, the Universal Clipboard flag (`PasteboardTypes.originFlags`) and empty items.
    static func withoutMarker(_ snapshot: PasteboardSnapshot) -> PasteboardSnapshot {
        var copy = snapshot
        copy.items = snapshot.items.compactMap { item in
            let reps = item.representations.filter { !PasteboardTypes.originFlags.contains($0.type) }
            return reps.isEmpty ? nil : PasteboardSnapshot.Item(representations: reps)
        }
        return copy
    }
}
