import Foundation

/// The raw content of a pasteboard: every type of every pasteboard item, in original order.
///
/// Produced by `PasteboardReader`, consumed by `ContentClassifier` / `ItemStore.insert(_:options:)`,
/// and rebuilt from storage by `ItemStore.snapshot(of:)` for pasting.
public struct PasteboardSnapshot: Hashable, Sendable {
    public struct Representation: Hashable, Sendable {
        /// Pasteboard type (UTI or legacy name).
        public var type: String
        public var data: Data

        public init(type: String, data: Data) {
            self.type = type
            self.data = data
        }
    }

    public struct Item: Hashable, Sendable {
        public var representations: [Representation]

        public init(representations: [Representation]) {
            self.representations = representations
        }

        public var types: [String] { representations.map(\.type) }

        public func data(for type: String) -> Data? {
            representations.first { $0.type == type }?.data
        }
    }

    public var items: [Item]
    /// `changeCount` of the pasteboard when it was read (0 for built snapshots).
    public var changeCount: Int
    /// True when a timeout or size limit dropped some representations.
    public var isPartial: Bool
    /// Types that were skipped because of size limits or timeouts.
    public var skippedTypes: [String]
    /// Item ids found in the own-write marker type `local.ablage.item-id` (empty for foreign content).
    public var markerItemIDs: [ItemID]
    /// True when macOS marked the content as coming from another device (Universal Clipboard).
    public var isRemote: Bool

    public init(
        items: [Item],
        changeCount: Int = 0,
        isPartial: Bool = false,
        skippedTypes: [String] = [],
        markerItemIDs: [ItemID] = [],
        isRemote: Bool = false
    ) {
        self.items = items
        self.changeCount = changeCount
        self.isPartial = isPartial
        self.skippedTypes = skippedTypes
        self.markerItemIDs = markerItemIDs
        self.isRemote = isRemote
    }

    public var isEmpty: Bool { items.allSatisfy { $0.representations.isEmpty } }

    /// All types of all items, in order.
    public var allTypes: [String] { items.flatMap(\.types) }

    /// First data for `type` across all items.
    public func firstData(for type: String) -> Data? {
        for item in items { if let data = item.data(for: type) { return data } }
        return nil
    }

    public var totalBytes: Int {
        items.reduce(0) { $0 + $1.representations.reduce(0) { $0 + $1.data.count } }
    }
}

/// A representation as persisted in the `representations` table.
public struct StoredRepresentation: Hashable, Sendable {
    /// Index of the pasteboard item this type belongs to.
    public var itemIndex: Int
    /// Position of the type inside its pasteboard item (original order).
    public var position: Int
    public var type: String
    public var size: Int
    public var storage: PayloadStorage

    public init(itemIndex: Int, position: Int, type: String, size: Int, storage: PayloadStorage) {
        self.itemIndex = itemIndex
        self.position = position
        self.type = type
        self.size = size
        self.storage = storage
    }

    public var blobRef: BlobRef? {
        if case .blob(let ref) = storage { return ref }
        return nil
    }
}
