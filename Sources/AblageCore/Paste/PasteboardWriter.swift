import AppKit

/// Writes snapshot items to a pasteboard with Ablage's own-write marker.
///
/// Never uses `currentHostOnly`, so Universal Clipboard keeps working (SPEC §2).
@MainActor
public enum PasteboardWriter {
    /// Replaces the pasteboard content. The marker (`local.ablage.item-id`, ids one per line) is added
    /// to the first pasteboard item. File-promise types and origin flags (marker, Universal Clipboard) of the
    /// stored content are left out. Returns the new change count,
    /// or nil if writing failed.
    @discardableResult
    public static func write(_ items: [PasteboardSnapshot.Item], markerIDs: [ItemID], to pasteboard: NSPasteboard) -> Int? {
        let pasteboardItems: [NSPasteboardItem] = items.enumerated().map { index, item in
            let pasteboardItem = NSPasteboardItem()
            for rep in item.representations where PasteboardTypes.isWrittenBack(rep.type) {
                pasteboardItem.setData(rep.data, forType: NSPasteboard.PasteboardType(rep.type))
            }
            if index == 0, !markerIDs.isEmpty {
                pasteboardItem.setString(
                    markerIDs.map(\.uuidString).joined(separator: "\n"),
                    forType: NSPasteboard.PasteboardType(PasteboardTypes.marker)
                )
            }
            return pasteboardItem
        }
        guard !pasteboardItems.isEmpty else { return nil }
        pasteboard.clearContents()
        guard pasteboard.writeObjects(pasteboardItems) else { return nil }
        return pasteboard.changeCount
    }
}
