import Foundation

/// What changed in the store. Delivered through `ItemStore.changes()`; `ItemStore.revision` increments on every change.
public struct StoreChange: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// New items were created (capture, import, new text item).
        case inserted
        /// Existing items moved to the front of the history (re-copy, own write).
        case bumped
        /// Item content or metadata changed (title, edit, OCR, link preview).
        case updated
        /// Items were deleted or left a list (pin/unpin/move also report `.membership`).
        case removed
        /// Items changed list membership or order (pin, unpin, reorder).
        case membership
        /// Deleted items were restored by undo.
        case restored
        /// Pinboards were created, renamed, recoloured, reordered or deleted.
        case pinboards
        /// App info (name, icon, header colour) was added or changed.
        case apps
        /// Bulk change (retention purge, erase history). Reload everything.
        case bulk
    }

    public var kind: Kind
    public var itemIDs: [ItemID]

    public init(kind: Kind, itemIDs: [ItemID] = []) {
        self.kind = kind
        self.itemIDs = itemIDs
    }
}
