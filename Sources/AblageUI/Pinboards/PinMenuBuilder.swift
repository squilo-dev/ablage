import AblageCore
import AppKit

/// Pinboard menus: "Anheften an ▸" (card context menu) and the tab menu.
extension PinboardController {
    /// "Anheften an ▸": every pinboard (checkmark where all `ids` already are), then "Neues Pinboard …".
    public func pinMenu(for ids: [ItemID]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let items = store.items(ids)
        for board in store.pinboards {
            let entry = ActionMenuItem(board.name) { [weak self] in self?.pin(ids, to: board.id) }
            entry.image = Self.dotImage(board.color.nsColor)
            if !items.isEmpty, items.allSatisfy({ $0.pinboardID == board.id }) { entry.state = .on }
            menu.addItem(entry)
        }
        if !store.pinboards.isEmpty { menu.addItem(.separator()) }
        menu.addItem(ActionMenuItem("Neues Pinboard\u{A0}…", keyEquivalent: "n", modifiers: [.command, .shift]) { [weak self] in
            self?.beginNewPinboard(pinning: ids)
        })
        return menu
    }

    /// Right-click on a tab. Pinboards: Umbenennen, Bearbeiten…, Löschen…; Verlauf: Neues Pinboard…
    func tabMenu(for list: ItemList) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false
        guard case .pinboard(let id) = list else {
            menu.addItem(ActionMenuItem("Neues Pinboard\u{A0}…", symbol: "plus", keyEquivalent: "n", modifiers: [.command, .shift]) {
                [weak self] in self?.beginNewPinboard(pinning: [])
            })
            return menu
        }
        guard store.pinboard(id) != nil else { return nil }
        menu.addItem(ActionMenuItem("Umbenennen", symbol: "character.cursor.ibeam") { [weak self] in
            self?.beginRename(id)
        })
        menu.addItem(ActionMenuItem("Bearbeiten\u{A0}…", symbol: "pencil") { [weak self] in self?.beginEdit(id) })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Löschen\u{A0}…", symbol: "trash") { [weak self] in self?.requestDelete(id) })
        return menu
    }

    static func dotImage(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5)).fill()
            return true
        }
    }
}
