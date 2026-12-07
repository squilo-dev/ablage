import AblageCore
import AppKit
import Observation

/// Pinboard actions of the panel (SPEC §7).
///
/// The shell calls: `selectNext()` / `selectPrevious()` (⌘→/⌘←), `beginNewPinboard(pinning:)` (+ button, ⇧⌘N,
/// "Neues Pinboard…"), `pinMenu(for:)` ("Anheften an ▸"), `unpin(_:)` ("Vom Pinboard lösen"), `intercept(_:)` (keys while a
/// pinboard sheet, the delete question or an inline rename is open), `dismiss()` (panel hidden).
/// Views: `PinboardTabsView` (tabs), `PinboardOverlay` (sheets), `PinboardReorderDropModifier` (cards).
@MainActor
@Observable
public final class PinboardController {
    @ObservationIgnored public let context: AppContext
    @ObservationIgnored public weak var panel: PanelModel?

    /// The open sheet "Neues Pinboard" / "Pinboard bearbeiten".
    public var draft: PinboardDraft?
    /// The pinboard whose delete question is shown.
    public private(set) var pendingDeletion: PinboardID?
    /// The tab whose name is being edited inline.
    public private(set) var renamingID: PinboardID?
    /// The name typed into the inline rename field so far.
    public var renameText = ""
    /// A tab being dragged to a new position.
    public internal(set) var tabDrag: TabDrag?
    /// The tab under cards being dragged (highlighted as drop target).
    public internal(set) var dropTarget: ItemList?
    /// Where dropped cards would land when reordering a pinboard.
    public internal(set) var insertion: CardInsertion?

    /// Measured tab widths (pinboard tabs only), for reordering by drag.
    @ObservationIgnored var tabWidths: [PinboardID: CGFloat] = [:]
    /// Longest pinboard name.
    public nonisolated static let maximumNameLength = 40

    public init(context: AppContext) {
        self.context = context
    }

    var store: ItemStore { context.store }

    // MARK: Tabs

    /// Tabs in order: Verlauf, then all pinboards.
    public var lists: [ItemList] {
        [.history] + store.pinboards.map { .pinboard($0.id) }
    }

    public func title(of list: ItemList) -> String {
        switch list {
        case .history: "Verlauf"
        case .pinboard(let id): store.pinboard(id)?.name ?? "Pinboard"
        }
    }

    public func select(_ list: ItemList) {
        panel?.show(list: list)
    }

    /// ⌘→ (does not wrap around).
    public func selectNext() {
        step(by: 1)
    }

    /// ⌘←.
    public func selectPrevious() {
        step(by: -1)
    }

    private func step(by delta: Int) {
        guard let panel else { return }
        let all = lists
        // From search results the step starts at the list behind the search.
        let current = all.firstIndex(of: panel.list) ?? 0
        let target = current + delta
        guard all.indices.contains(target) else { return beep() }
        panel.show(list: all[target])
    }

    // MARK: New and edit sheet

    /// "+" / ⇧⌘N / "Neues Pinboard…" (then `ids` are pinned to the new pinboard).
    public func beginNewPinboard(pinning ids: [ItemID]) {
        closeAll()
        draft = PinboardDraft(
            mode: .create(pinning: ids), name: "", color: PinboardColor.suggested(forIndex: store.pinboards.count)
        )
    }

    /// "Bearbeiten…" in the tab menu.
    public func beginEdit(_ id: PinboardID) {
        guard let board = store.pinboard(id) else { return }
        closeAll()
        draft = PinboardDraft(mode: .edit(id), name: board.name, color: board.color)
    }

    /// "Erstellen" / "Sichern". A blank name keeps the sheet open.
    public func commitDraft() {
        guard let draft else { return }
        guard let name = Self.validName(draft.name) else { return beep() }
        do {
            switch draft.mode {
            case .create(let ids):
                let board = try store.createPinboard(name: name, color: draft.color)
                self.draft = nil
                if ids.isEmpty {
                    panel?.show(list: .pinboard(board.id))
                } else {
                    try store.pin(ids, to: board.id)
                }
            case .edit(let id):
                try store.updatePinboard(id, name: name, color: draft.color)
                self.draft = nil
            }
        } catch {
            self.draft = nil
            beep()
        }
        panel?.focusStrip()
    }

    public func cancelDraft() {
        draft = nil
        panel?.focusStrip()
    }

    /// Trimmed name, at most `maximumNameLength` characters; nil when blank.
    nonisolated static func validName(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(maximumNameLength))
    }

    // MARK: Delete

    /// "Löschen…" in the tab menu: asks first.
    public func requestDelete(_ id: PinboardID) {
        guard store.pinboard(id) != nil else { return }
        closeAll()
        pendingDeletion = id
    }

    /// The question for the pending deletion: title and text (SPEC §7).
    public var deletionQuestion: (title: String, message: String)? {
        guard let id = pendingDeletion, let board = store.pinboard(id) else { return nil }
        return (Self.deleteTitle(name: board.name), Self.deleteMessage)
    }

    static func deleteTitle(name: String) -> String { "„\(name)“ löschen?" }
    static let deleteMessage = "Das Pinboard und alle Inhalte werden gelöscht. Das kann nicht rückgängig gemacht werden."

    /// Deletes the pinboard. When it was shown, the panel opens Verlauf (like Paste).
    public func confirmDelete() {
        guard let id = pendingDeletion else { return }
        pendingDeletion = nil
        let shown = panel.map { $0.list == .pinboard(id) && !$0.showsSearchResults } ?? false
        do {
            try store.deletePinboard(id)
            if shown { panel?.show(list: .history) }
        } catch {
            beep()
        }
        panel?.focusStrip()
    }

    public func cancelDelete() {
        pendingDeletion = nil
        panel?.focusStrip()
    }

    // MARK: Inline rename

    /// Double-click on a tab or "Umbenennen" in its menu.
    public func beginRename(_ id: PinboardID) {
        guard let board = store.pinboard(id) else { return }
        closeAll()
        renameText = board.name
        renamingID = id
    }

    /// Saves the new name; a blank name keeps the old one.
    public func commitRename(_ id: PinboardID, name: String) {
        guard renamingID == id else { return }
        renamingID = nil
        if let name = Self.validName(name), name != store.pinboard(id)?.name {
            do { try store.updatePinboard(id, name: name) } catch { beep() }
        }
        panel?.focusStrip()
    }

    public func cancelRename() {
        renamingID = nil
        panel?.focusStrip()
    }

    // MARK: Keys and state

    /// A sheet or the delete question is open: the panel behind it takes no input.
    public var isModal: Bool { draft != nil || pendingDeletion != nil }

    /// A pinboard text field is open (the key router then treats focus as `.other`).
    public var capturesTextInput: Bool { draft != nil || renamingID != nil }

    /// Called by `PanelModel.perform` first. Returns true when the command was handled here.
    public func intercept(_ command: PanelCommand) -> Bool {
        if isModal {
            switch command {
            case .escape:
                if draft != nil { cancelDraft() } else { cancelDelete() }
            case .paste:
                if pendingDeletion != nil { confirmDelete() } else { commitDraft() }
            case .togglePanel:
                dismiss()
                panel?.host?.hidePanel()
            case .textEdit(let action):
                NSApp.sendAction(action.selector, to: nil, from: nil)
            default:
                break
            }
            return true
        }
        if renamingID != nil, command == .escape {
            cancelRename()
            return true
        }
        return false
    }

    /// Panel hidden: closes sheets, the delete question and drags without saving. An inline tab rename keeps
    /// what was typed, like leaving the field.
    public func dismiss() {
        if let id = renamingID { commitRename(id, name: renameText) }
        closeAll()
    }

    private func closeAll() {
        draft = nil
        pendingDeletion = nil
        renamingID = nil
        tabDrag = nil
        dropTarget = nil
        insertion = nil
        panel?.prompt = nil
    }

    // MARK: Pinning

    public func pin(_ ids: [ItemID], to pinboardID: PinboardID) {
        do { try store.pin(ids, to: pinboardID) } catch { beep() }
    }

    /// "Vom Pinboard lösen".
    public func unpin(_ ids: [ItemID]) {
        do { try store.unpin(ids) } catch { beep() }
    }

    /// Cards dropped on a tab: pin to that pinboard. Returns true when the drop was accepted.
    @discardableResult
    public func handleDrop(_ ids: [ItemID], on list: ItemList) -> Bool {
        dropTarget = nil
        guard !ids.isEmpty, case .pinboard(let id) = list, store.pinboard(id) != nil else { return false }
        pin(ids, to: id)
        return true
    }

    func beep() {
        guard !context.isSnapshot else { return }
        NSSound.beep()
    }
}

/// State of the sheet "Neues Pinboard" / "Pinboard bearbeiten".
public struct PinboardDraft: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        /// New pinboard; the ids are pinned to it ("Anheften an ▸ Neues Pinboard…").
        case create(pinning: [ItemID])
        case edit(PinboardID)
    }

    public var mode: Mode
    public var name: String
    public var color: PinboardColor

    public var isNew: Bool {
        if case .create = mode { return true }
        return false
    }

    public var title: String { isNew ? "Neues Pinboard" : "Pinboard bearbeiten" }
    public var confirmTitle: String { isNew ? "Erstellen" : "Sichern" }
    public var canCommit: Bool { PinboardController.validName(name) != nil }
}
