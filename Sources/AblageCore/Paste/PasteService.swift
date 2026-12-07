import AppKit

public enum PasteOutcome: Sendable, Hashable {
    /// Written to the pasteboard and ⌘V sent to the frontmost app.
    case pasted
    /// Written to the pasteboard only (mode "In die Zwischenablage" or a copy action).
    case copied
    /// Written to the pasteboard; direct paste was wanted but Accessibility is not granted.
    /// The UI shows the "Direkt in <App> einfügen?" prompt.
    case needsAccessibility
    /// Nothing was written (unknown ids or the write failed).
    case failed
}

/// Writes items to the pasteboard and performs direct paste (SPEC §5).
///
/// The marker type makes the monitor treat the write as an own write (bump, no new item).
@MainActor
public final class PasteService {
    public let store: ItemStore
    public let pasteboard: NSPasteboard

    /// Posts ⌘V. Replaceable in tests (tests must never post real key events).
    public var postKeystroke: () -> Bool = { DirectPaste.postCommandV() }
    /// Accessibility check. Replaceable in tests.
    public var isAccessibilityTrusted: () -> Bool = { DirectPaste.isTrusted }

    public init(store: ItemStore, pasteboard: NSPasteboard) {
        self.store = store
        self.pasteboard = pasteboard
    }

    /// The pasteboard content for `ids` (in the given order) without writing it.
    public func content(for ids: [ItemID], plainText: Bool) -> [PasteboardSnapshot.Item] {
        let sources = store.items(ids).map { item in
            PasteComposer.Source(
                item: item,
                snapshot: store.snapshot(of: item.id) ?? PasteboardSnapshot(items: []),
                plainText: store.plainText(of: item)
            )
        }
        guard !sources.isEmpty else { return [] }
        return PasteComposer.compose(sources, plainText: plainText)
    }

    /// Writes the items to the pasteboard (⌘C, or the first step of pasting).
    /// `ids` in selection/visual order. Returns false if nothing was written.
    @discardableResult
    public func copy(_ ids: [ItemID], plainText: Bool = false) -> Bool {
        let items = content(for: ids, plainText: plainText)
        guard !items.isEmpty else { return false }
        let existing = store.items(ids).map(\.id)
        return PasteboardWriter.write(items, markerIDs: existing, to: pasteboard) != nil
    }

    /// Writes the items and, in mode `.activeApp` with Accessibility, sends ⌘V after `delay`
    /// (time for the panel to hide). Call after hiding the panel.
    public func paste(
        _ ids: [ItemID],
        plainText: Bool,
        mode: PasteMode,
        delay: Duration = .milliseconds(40)
    ) async -> PasteOutcome {
        guard copy(ids, plainText: plainText) else { return .failed }
        guard mode == .activeApp else { return .copied }
        guard isAccessibilityTrusted() else { return .needsAccessibility }
        if delay > .zero { try? await Task.sleep(for: delay) }
        return postKeystroke() ? .pasted : .needsAccessibility
    }
}
