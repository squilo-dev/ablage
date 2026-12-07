import AblageCore
import AppKit

/// Executes key commands. Keys of other areas call their controllers (search, pinboards, preview, edit, settings).
extension PanelModel {
    /// Returns false when the command does not apply (the key then goes on to the focused view).
    @discardableResult
    public func perform(_ command: PanelCommand) -> Bool {
        if pinboards.intercept(command) { return true }
        if prompt != nil { return performInPrompt(command) }
        switch command {
        case .move(let delta): move(by: delta, extend: false)
        case .extend(let delta): move(by: delta, extend: true)
        case .selectFirst: selectFirst()
        case .selectLast: selectLast()
        case .selectAll: selectAll()
        case .paste(let plainText): pasteSelection(plainText: plainText)
        case .copy: copySelection()
        case .preview: togglePreview()
        case .open: openSelection()
        case .rename:
            guard let item = primarySelection else { return true }
            edit.beginRename(item)
        case .edit:
            guard let item = primarySelection else { return true }
            edit.edit(item)
        case .newItem: edit.newTextItem(in: showsSearchResults ? .history : list)
        case .delete: requestDeleteSelection()
        case .undo: undoDelete()
        case .find: search.find()
        case .toggleSearchFocus: return search.toggleFocus()
        case .focusResults: return search.focusResults()
        case .searchKey(let key): return search.handle(key)
        case .revealInList:
            guard let item = primarySelection, selection.count == 1 else { NSSound.beep(); return true }
            search.reveal(item)
        case .newPinboard: pinboards.beginNewPinboard(pinning: [])
        case .nextList: pinboards.selectNext()
        case .previousList: pinboards.selectPrevious()
        case .togglePause: togglePause()
        case .settings: host?.openSettings(.general)
        case .escape: escape()
        case .togglePanel: host?.hidePanel()
        case .type(let text):
            // Typing reaches the strip only when a rename field does not have the keyboard: end that rename, so it
            // cannot stay open out of sight behind the search.
            edit.commitPendingRename()
            search.beginTyping(text)
        case .textEdit(let action): NSApp.sendAction(action.selector, to: nil, from: nil)
        }
        return true
    }

    /// Esc: close preview, rename, filter browser or search, otherwise hide the panel.
    public func escape() {
        if preview.isVisible { return preview.close() }
        if edit.renamingItemID != nil { return edit.cancelRename() }
        if search.escape() { return }
        host?.hidePanel()
    }

    /// Space toggles the preview of the selection.
    public func togglePreview() {
        if preview.isVisible { return preview.close() }
        let items = selectedItems
        guard !items.isEmpty else { return }
        let index = cursor.flatMap { id in items.firstIndex { $0.id == id } } ?? 0
        preview.show(items: items, selectedIndex: index)
    }

    private func performInPrompt(_ command: PanelCommand) -> Bool {
        switch (command, prompt) {
        case (.escape, _):
            prompt = nil
        case (.paste, .confirmDelete?):
            confirmDelete()
        case (.paste, .accessibility?):
            resolveAccessibilityPrompt(.allowAccess)
        case (.togglePanel, _):
            prompt = nil
            host?.hidePanel()
        default:
            break
        }
        return true
    }
}
