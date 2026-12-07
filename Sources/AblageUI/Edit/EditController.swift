import AblageCore
import AppKit
import Observation

/// Editing items (SPEC §7): editor windows (⌘E), inline rename (⌘R, click on the title), new text item (⌘N).
///
/// One editor is open at a time. It is a non-activating panel above the Ablage panel, so the app the user
/// works in stays frontmost and still receives the paste. In snapshot mode (`context.isSnapshot`) no window
/// is shown; the session is still created, so tests and snapshots can drive it.
@MainActor
@Observable
public final class EditController {
    @ObservationIgnored public let context: AppContext
    @ObservationIgnored public weak var panel: PanelModel?
    /// The card whose title is being edited.
    public private(set) var renamingItemID: ItemID?
    /// The title typed into the rename field so far.
    public var renameText = ""
    /// The open editor.
    public private(set) var session: EditorSession?

    @ObservationIgnored var window: EditorWindowController?

    public init(context: AppContext) {
        self.context = context
    }

    // MARK: Editors

    /// ⌘E: "Text bearbeiten" / "Link bearbeiten" / "Bild bearbeiten" / "Farbe bearbeiten". Files cannot be edited.
    public func edit(_ item: ClipItem) {
        if let session {
            if session.itemID == item.id {
                window?.bringToFront()
                return
            }
            // Another editor is open: close it first (asks when it has changes), then open this one.
            window?.bringToFront()
            session.requestClose { [weak self] in self?.edit(item) }
            return
        }
        guard let session = makeSession(for: item) else { return beep() }
        open(session)
    }

    /// ⌘N: "Neuer Texteintrag" in the given list (history or a pinboard).
    public func newTextItem(in list: ItemList) {
        if let session {
            window?.bringToFront()
            session.requestClose { [weak self] in self?.newTextItem(in: list) }
            return
        }
        open(makeNewTextSession(in: list))
    }

    /// The editor for an item, without a window. `nil` for files.
    public func makeSession(for item: ClipItem) -> EditorSession? {
        let store = context.store
        let target = targetList(for: item)
        let session: EditorSession
        switch item.kind {
        case .text:
            session = EditorSession(kind: .text, itemID: item.id, targetList: target,
                                    content: .text(TextDocument.load(item, store: store)), context: context)
        case .link:
            session = EditorSession(kind: .link, itemID: item.id, targetList: target,
                                    content: .link(LinkDocument(item)), context: context)
        case .color:
            session = EditorSession(kind: .color, itemID: item.id, targetList: target,
                                    content: .color(ColorDocument(item)), context: context)
        case .image:
            let document = ImageDocument(item, store: store)
            session = EditorSession(kind: .image, itemID: item.id, targetList: target,
                                    content: .image(document), context: context)
            Task { @MainActor in await document.load() }
        case .file:
            return nil
        }
        session.controller = self
        return session
    }

    public func makeNewTextSession(in list: ItemList) -> EditorSession {
        let session = EditorSession(kind: .newText, itemID: nil, targetList: validated(list),
                                    content: .text(TextDocument(plain: "")), context: context)
        session.controller = self
        return session
    }

    private func open(_ session: EditorSession) {
        self.session = session
        // The preview floats above the editor's place; it would cover the editor.
        panel?.preview.close()
        guard !context.isSnapshot else { return }
        let controller = EditorWindowController(session: session)
        window = controller
        controller.show()
    }

    /// Quitting Ablage (⌘Q, "Ablage beenden", logging out) while an editor has unsaved changes: brings the editor
    /// to the front and asks "Änderungen sichern?". `reply(true)` after Sichern or Verwerfen (Ablage quits),
    /// `reply(false)` after Abbrechen or a failed save (Ablage keeps running).
    public func terminationReply(_ reply: @escaping @MainActor (Bool) -> Void) -> NSApplication.TerminateReply {
        guard let session, session.needsConfirmation else { return .terminateNow }
        // A save is running and closes the editor when it is done; quitting now could lose it.
        guard !session.isSaving else { return .terminateCancel }
        window?.bringToFront()
        session.requestClose(then: { reply(true) }, ifCancelled: { reply(false) })
        return .terminateLater
    }

    /// Called by the session when it closed (saved, discarded or unchanged).
    func sessionDidClose(_ closed: EditorSession, savedID: ItemID?) {
        guard closed === session else { return }
        session = nil
        window?.close()
        window = nil
        if let savedID, closed.itemID == nil {
            didCreateItem(savedID, in: closed.targetList)
        }
        refocusPanel()
    }

    /// "Bei Bildschirmfreigabe anzeigen" changed: the open editor follows at once.
    public func applySharingType() {
        window?.applySharingType()
    }

    /// A new item was created (⌘N, "Text erkennen"): show it selected in its list.
    func didCreateItem(_ id: ItemID, in list: ItemList) {
        guard let panel else { return }
        if panel.isVisible || context.isSnapshot {
            panel.show(list: list, select: id)
        }
    }

    /// The list new items from this item go to: the panel's list when it holds the item, else the history.
    private func targetList(for item: ClipItem) -> ItemList {
        if let panel, !panel.showsSearchResults, item.belongs(to: panel.list) { return panel.list }
        return .history
    }

    private func validated(_ list: ItemList) -> ItemList {
        if case .pinboard(let id) = list, context.store.pinboard(id) == nil { return .history }
        return list
    }

    /// Gives the keyboard back to the Ablage panel after an editor or rename.
    private func refocusPanel() {
        guard !context.isSnapshot, let panel, panel.isVisible else { return }
        EditorWindowController.panelWindow()?.makeKey()
        panel.focusStrip()
    }

    // MARK: Rename

    /// ⌘R or click on the title of the selected card.
    public func beginRename(_ item: ClipItem) {
        renameText = item.title ?? ""
        renamingItemID = item.id
    }

    /// The panel closes during a rename (click into another app, ⇧⌘V): keeps what was typed, like leaving the field.
    public func commitPendingRename() {
        guard let id = renamingItemID else { return }
        commitRename(id, title: renameText)
    }

    /// Saves the title; empty resets to the type name. Unchanged titles are not written.
    public func commitRename(_ id: ItemID, title: String) {
        guard renamingItemID == id else { return }
        renamingItemID = nil
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = context.store.item(id)?.title ?? ""
        if value != current {
            do { try context.store.setTitle(value, for: id) } catch { beep() }
        }
        panel?.focusStrip()
    }

    private func beep() {
        if !context.isSnapshot { NSSound.beep() }
    }

    public func cancelRename() {
        guard renamingItemID != nil else { return }
        renamingItemID = nil
        panel?.focusStrip()
    }
}
