import AblageCore
import AppKit
import Observation

/// The editor windows (SPEC §7).
public enum EditorKind: String, Sendable {
    case text, newText, link, color, image

    /// Window title.
    public var title: String {
        switch self {
        case .text: "Text bearbeiten"
        case .newText: "Neuer Texteintrag"
        case .link: "Link bearbeiten"
        case .color: "Farbe bearbeiten"
        case .image: "Bild bearbeiten"
        }
    }

    /// Default content size of the window.
    var size: CGSize {
        switch self {
        case .text, .newText: CGSize(width: 620, height: 440)
        case .link: CGSize(width: 520, height: 186)
        case .color: CGSize(width: 440, height: 352)
        case .image: CGSize(width: 660, height: 520)
        }
    }

    var minimumSize: CGSize {
        switch self {
        case .text, .newText: CGSize(width: 420, height: 260)
        case .link: CGSize(width: 420, height: 186)
        case .color: CGSize(width: 440, height: 352)
        case .image: CGSize(width: 560, height: 380)
        }
    }

    var isResizable: Bool { self != .color && self != .link }
}

/// What an editor edits.
public enum EditorContent {
    case text(TextDocument)
    case link(LinkDocument)
    case color(ColorDocument)
    case image(ImageDocument)
}

/// One open editor: the document, the save logic and the unsaved-changes guard.
@MainActor
@Observable
public final class EditorSession: Identifiable {
    public let id = UUID()
    public let kind: EditorKind
    /// The edited item; `nil` for "Neuer Texteintrag".
    public let itemID: ItemID?
    /// Where new items go (⌘N, "Text erkennen").
    public let targetList: ItemList
    public let content: EditorContent
    /// "Änderungen sichern?" is shown.
    public private(set) var isConfirmingClose = false
    public private(set) var isSaving = false
    public var errorMessage: String?
    /// Last confirmation line ("Neuer Texteintrag erstellt.").
    public var notice: String?

    @ObservationIgnored let context: AppContext
    @ObservationIgnored weak var controller: EditController?
    /// Runs after the editor closed through the guard (e.g. open the next editor, quit).
    @ObservationIgnored private var afterClose: (() -> Void)?
    /// Runs when the editor stays open instead: "Abbrechen", or "Sichern" failed.
    @ObservationIgnored private var afterCancel: (() -> Void)?
    @ObservationIgnored private var saveInFlight = false

    init(kind: EditorKind, itemID: ItemID?, targetList: ItemList, content: EditorContent, context: AppContext) {
        self.kind = kind
        self.itemID = itemID
        self.targetList = targetList
        self.content = content
        self.context = context
    }

    public var title: String { kind.title }

    public var hasChanges: Bool {
        switch content {
        case .text(let document): document.hasChanges
        case .link(let document): document.hasChanges
        case .color(let document): document.hasChanges
        case .image(let document): document.hasChanges
        }
    }

    public var isBusy: Bool {
        if isSaving { return true }
        if case .image(let document) = content { return document.isBusy }
        return false
    }

    /// True when closing would lose something (a blank new item loses nothing).
    public var needsConfirmation: Bool {
        guard hasChanges else { return false }
        if itemID == nil, case .text(let document) = content { return !document.isBlank }
        return true
    }

    /// Why "Sichern" is not possible although something changed.
    public var saveBlocker: String? {
        switch content {
        case .text(let document): document.isBlank ? "Leerer Text wird nicht gesichert." : nil
        case .link(let document): document.validationMessage
        case .color(let document): document.isValid ? nil : "Kein gültiger HEX-Wert."
        case .image(let document): document.state == .ready ? nil : "Bild nicht geladen."
        }
    }

    /// "Sichern" is enabled.
    public var canSave: Bool {
        guard !isBusy else { return false }
        switch content {
        case .text(let document):
            return itemID == nil ? !document.isBlank : document.hasChanges && !document.isBlank
        case .link(let document): return document.hasChanges && document.isValid
        case .color(let document): return document.hasChanges && document.isValid
        case .image(let document): return document.hasChanges && document.state == .ready
        }
    }

    // MARK: Saving

    /// Writes the edit through the Core API (`replaceContent`, `insert`). Returns the saved item id.
    @discardableResult
    public func save() async -> ItemID? {
        guard canSave else { return nil }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        let store = context.store
        do {
            switch content {
            case .text(let document):
                let snapshot = document.snapshot()
                guard let itemID else {
                    return try await store.insert(snapshot, options: Self.newItemOptions(in: targetList)).item.id
                }
                try await store.replaceContent(of: itemID, with: snapshot)
            case .link(let document):
                guard let itemID, let url = document.url else { return nil }
                try await store.replaceContent(of: itemID, with: SnapshotBuilder.link(url, title: document.trimmedTitle))
                try store.setLinkTitle(document.trimmedTitle, for: itemID)
            case .color(let document):
                guard let itemID, let snapshot = SnapshotBuilder.color(hex: document.hex) else { return nil }
                try await store.replaceContent(of: itemID, with: snapshot)
            case .image(let document):
                guard let itemID, let png = document.pngData() else { return nil }
                try await store.replaceContent(of: itemID, with: SnapshotBuilder.image(png, type: .png))
            }
            return itemID
        } catch ItemStoreError.itemNotFound {
            errorMessage = "Der Eintrag ist nicht mehr vorhanden."
        } catch {
            errorMessage = "Sichern fehlgeschlagen."
        }
        return nil
    }

    /// New items: in the history, or only in the pinboard when ⌘N was pressed there. Never merged with an
    /// existing item of the same content (an explicit new item stays new).
    static func newItemOptions(in list: ItemList) -> InsertOptions {
        switch list {
        case .history: InsertOptions(source: nil, deduplicate: false)
        case .pinboard(let id): InsertOptions(source: nil, inHistory: false, pinboardID: id, deduplicate: false)
        }
    }

    /// "Sichern": saves and closes. A second ⌘S while saving does nothing (no duplicate new items).
    public func saveAndClose() {
        guard !saveInFlight else { return }
        guard canSave else {
            // Nothing changed: Sichern simply closes.
            if !hasChanges, !isBusy, itemID != nil { finish(savedID: nil) }
            return
        }
        saveInFlight = true
        Task { @MainActor in
            defer { saveInFlight = false }
            if let saved = await save() {
                finish(savedID: saved)
            } else {
                // Stays open with the error message; a pending close (e.g. quitting) does not happen.
                afterClose = nil
                runAfterCancel()
            }
        }
    }

    // MARK: Closing

    /// Close button, Esc, ⌘W, quitting: asks first when there are unsaved changes. `action` runs after the editor
    /// closed, `cancelled` when it stays open ("Abbrechen", failed save, or a newer close request took over).
    public func requestClose(then action: (() -> Void)? = nil, ifCancelled cancelled: (() -> Void)? = nil) {
        guard !isSaving else { return }
        runAfterCancel()
        afterClose = action
        afterCancel = cancelled
        if needsConfirmation {
            isConfirmingClose = true
        } else {
            finish(savedID: nil)
        }
    }

    /// "Verwerfen": closes without saving.
    public func discard() {
        isConfirmingClose = false
        finish(savedID: nil)
    }

    /// Answer to "Änderungen sichern?".
    public enum CloseChoice: Sendable { case save, discard, cancel }

    public func resolveClose(_ choice: CloseChoice) {
        guard isConfirmingClose else { return }
        switch choice {
        case .cancel:
            isConfirmingClose = false
            afterClose = nil
            runAfterCancel()
        case .discard:
            discard()
        case .save:
            isConfirmingClose = false
            if canSave {
                saveAndClose()
            } else {
                // Invalid input (empty URL, bad hex): stay open so it can be fixed.
                afterClose = nil
                errorMessage = saveBlocker ?? "Sichern nicht möglich."
                runAfterCancel()
            }
        }
    }

    private func finish(savedID: ItemID?) {
        let action = afterClose
        afterClose = nil
        afterCancel = nil
        controller?.sessionDidClose(self, savedID: savedID)
        action?()
    }

    private func runAfterCancel() {
        let cancelled = afterCancel
        afterCancel = nil
        cancelled?()
    }

    // MARK: Text erkennen

    /// "Text erkennen": recognises the text of the image and stores it as a new text item.
    public func recognizeTextAsNewItem() {
        guard case .image(let document) = content else { return }
        Task { @MainActor in
            guard let text = await document.recognizeText() else { return }
            do {
                let result = try await context.store.insert(SnapshotBuilder.text(text), options: Self.newItemOptions(in: targetList))
                notice = "Neuer Texteintrag mit \(GermanFormat.characters(result.item.charCount))."
                controller?.didCreateItem(result.item.id, in: targetList)
            } catch {
                errorMessage = "Texteintrag konnte nicht erstellt werden."
            }
        }
    }
}
