import AppKit

/// Reads every type of every pasteboard item into a `PasteboardSnapshot`, off the main thread,
/// with size limits and time limits so slow or huge providers never block capture or the UI.
///
/// Reading order and limits (`PasteboardReadPlan`, `PasteboardReadSession`):
/// - The content of every item (text, file URL, URL, colour, else image or rich text) is read first and waited
///   for while the pasteboard keeps the copy, up to `contentTimeout`. An app that renders its text slowly on
///   request (large spreadsheet ranges, Universal Clipboard) therefore does not lose the copy.
/// - All other types share `timeout`; a single type that takes longer than `typeTimeout` is skipped.
/// - Text types macOS derives from UTF-8 text are not read (pasting the UTF-8 text back recreates them).
/// - As soon as the pasteboard changes, the read ends with what was read so far: those data belong to the
///   copy that was seen, anything later can no longer be loaded.
public struct PasteboardReader: Sendable {
    /// Representations larger than this are skipped (snapshot is marked partial).
    public var maxRepresentationBytes: Int
    /// Reading stops adding representations once this total is reached.
    public var maxTotalBytes: Int
    /// Budget for the secondary types once the content is read. Then the snapshot is returned partial.
    public var timeout: Duration
    /// A secondary type that takes longer than this is skipped; reading goes on with the next type.
    public var typeTimeout: Duration
    /// How long to wait for the content itself while the pasteboard is unchanged. After that the copy is given up
    /// (`.timedOut`).
    public var contentTimeout: Duration

    public init(
        maxRepresentationBytes: Int = 128 * 1024 * 1024,
        maxTotalBytes: Int = 256 * 1024 * 1024,
        timeout: Duration = .seconds(3),
        typeTimeout: Duration = .seconds(1),
        contentTimeout: Duration = .seconds(60)
    ) {
        self.maxRepresentationBytes = maxRepresentationBytes
        self.maxTotalBytes = maxTotalBytes
        self.timeout = timeout
        self.typeTimeout = typeTimeout
        self.contentTimeout = contentTimeout
    }

    public enum Outcome: Sendable {
        /// A consistent snapshot of one generation (possibly partial).
        case snapshot(PasteboardSnapshot)
        /// The pasteboard has no items or no readable data.
        case empty
        /// The pasteboard changed before anything of the expected copy could be read.
        case changedDuringRead
        /// The source app did not deliver any content within `contentTimeout`.
        case timedOut
    }

    /// The own-write marker of generation `changeCount` (fast path, no full read). The marker is written eagerly
    /// by Ablage, and foreign content does not list the type, so this never waits for another app.
    static func markerItemIDs(in source: any PasteboardSource, changeCount: Int) -> [ItemID] {
        guard let data = source.firstItemData(for: PasteboardTypes.marker, changeCount: changeCount),
              let string = String(data: data, encoding: .utf8) else { return [] }
        return parseMarker(string)
    }

    static func parseMarker(_ string: String) -> [ItemID] {
        string.split(whereSeparator: \.isNewline).compactMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespaces)) }
    }

    /// Reads the whole pasteboard on background threads. Runs on the caller's actor and only waits there,
    /// so the pasteboard object does not cross isolation domains in Swift's sense.
    public nonisolated(nonsending) func read(_ pasteboard: NSPasteboard, expecting changeCount: Int? = nil) async -> Outcome {
        await read(SystemPasteboardSource(pasteboard), expecting: changeCount)
    }

    /// Reads the current generation of `source`. With `expecting`, a pasteboard that has already moved on to a
    /// newer copy is not read (`.changedDuringRead`): that copy is read by its own capture.
    public nonisolated(nonsending) func read(_ source: any PasteboardSource, expecting changeCount: Int? = nil) async -> Outcome {
        let session = PasteboardReadSession(source: source, limits: self, expectedChangeCount: changeCount)
        return await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
            session.begin(continuation)
        }
    }
}
