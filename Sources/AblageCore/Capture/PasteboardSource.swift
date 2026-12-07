import AppKit

/// One generation of pasteboard content (one `changeCount`): the types of every item and a loader for their data.
///
/// The types are known without asking the source app. Loading data can block for a long time when the app
/// provides a type lazily, so `data(item:type:)` is only called off the main thread. Data loaded from a
/// generation always belongs to it: after the pasteboard changes, the loader returns nil.
public struct PasteboardGeneration: Sendable {
    public var changeCount: Int
    /// Types of each pasteboard item, in original order.
    public var itemTypes: [[String]]
    private let load: @Sendable (_ item: Int, _ type: String) -> Data?

    public init(changeCount: Int, itemTypes: [[String]], load: @escaping @Sendable (_ item: Int, _ type: String) -> Data?) {
        self.changeCount = changeCount
        self.itemTypes = itemTypes
        self.load = load
    }

    public func data(item: Int, type: String) -> Data? {
        load(item, type)
    }
}

/// Where the monitor and the reader get pasteboard content from. `SystemPasteboardSource` wraps an
/// `NSPasteboard`; tests use scripted sources with delays.
public protocol PasteboardSource: AnyObject, Sendable {
    /// The current change count. Cheap and callable from any thread.
    var changeCount: Int { get }
    /// The items of the current generation (types only, no data). Nil when the pasteboard is empty.
    func currentGeneration() -> PasteboardGeneration?
    /// Data of `type` in the first item, if the first item of generation `changeCount` lists that type.
    /// Meant for the own-write marker, which Ablage writes eagerly: foreign content does not list it, so this
    /// never waits for another app and is cheap enough for the main thread.
    func firstItemData(for type: String, changeCount: Int) -> Data?
}

extension PasteboardSource {
    public func firstItemData(for type: String, changeCount: Int) -> Data? {
        guard let generation = currentGeneration(), generation.changeCount == changeCount,
              generation.itemTypes.first?.contains(type) == true else { return nil }
        return generation.data(item: 0, type: type)
    }
}

/// An `NSPasteboard` as `PasteboardSource`. NSPasteboard can be read from background threads.
public final class SystemPasteboardSource: PasteboardSource, @unchecked Sendable {
    public let pasteboard: NSPasteboard

    public init(_ pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
    }

    public var changeCount: Int { pasteboard.changeCount }

    public func currentGeneration() -> PasteboardGeneration? {
        // Items and their change count must belong together: retry if a copy lands in between.
        for _ in 0..<3 {
            let before = pasteboard.changeCount
            guard let items = pasteboard.pasteboardItems, !items.isEmpty else { return nil }
            guard pasteboard.changeCount == before else { continue }
            let box = PasteboardItemsBox(items: items)
            return PasteboardGeneration(changeCount: before, itemTypes: items.map { $0.types.map(\.rawValue) }) { index, type in
                guard box.items.indices.contains(index) else { return nil }
                return box.items[index].data(forType: NSPasteboard.PasteboardType(type))
            }
        }
        return nil
    }

    public func firstItemData(for type: String, changeCount: Int) -> Data? {
        let pasteboardType = NSPasteboard.PasteboardType(type)
        guard pasteboard.changeCount == changeCount, let first = pasteboard.pasteboardItems?.first,
              first.types.contains(pasteboardType), pasteboard.changeCount == changeCount else { return nil }
        return first.data(forType: pasteboardType)
    }
}

/// Pasteboard items are bound to their generation and safe to read from any thread.
private struct PasteboardItemsBox: @unchecked Sendable {
    let items: [NSPasteboardItem]
}
