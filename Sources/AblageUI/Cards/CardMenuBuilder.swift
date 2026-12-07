import AblageCore
import AppKit

/// The card context menu (SPEC §5). Entries of other areas call their controllers.
@MainActor
struct CardMenuBuilder {
    let model: PanelModel

    func menu(for ids: [ItemID]) -> NSMenu {
        let store = model.context.store
        let items = store.items(ids)
        let menu = NSMenu()
        menu.autoenablesItems = false
        guard let first = items.first else { return menu }
        let single = items.count == 1

        let pasteTitle = model.targetApp.map { "Einfügen in \($0.name)" } ?? "Einfügen"
        menu.addItem(ActionMenuItem(pasteTitle, symbol: "arrow.down.doc", keyEquivalent: "\r", modifiers: []) {
            model.paste(ids, plainText: false)
        })
        if items.contains(where: { $0.kind.isTextLike }) {
            menu.addItem(ActionMenuItem("Als reinen Text einfügen", symbol: "textformat", keyEquivalent: "\r", modifiers: [.shift]) {
                model.paste(ids, plainText: true)
            })
        }
        menu.addItem(ActionMenuItem("Kopieren", symbol: "doc.on.doc", keyEquivalent: "c") {
            model.copySelection()
        })
        menu.addItem(.separator())

        menu.addItem(ActionMenuItem("Vorschau", symbol: "eye", keyEquivalent: " ", modifiers: []) {
            model.togglePreview()
        })
        if single, !model.openableURLs(for: first).isEmpty {
            menu.addItem(ActionMenuItem("Öffnen", symbol: "arrow.up.forward.app", keyEquivalent: "o") {
                model.open(first)
                model.host?.hidePanel()
            })
            if let openWith = openWithMenu(for: first) {
                menu.addItem(NSMenu.submenuItem("Öffnen mit", menu: openWith))
            }
        }
        if single, first.kind == .file {
            menu.addItem(ActionMenuItem("Im Finder zeigen", symbol: "folder") { model.revealInFinder(first) })
        }
        menu.addItem(.separator())

        if single {
            menu.addItem(ActionMenuItem("Umbenennen", symbol: "character.cursor.ibeam", keyEquivalent: "r") {
                model.edit.beginRename(first)
            })
            if first.kind != .file {
                menu.addItem(ActionMenuItem("Bearbeiten", symbol: "pencil", keyEquivalent: "e") {
                    model.edit.edit(first)
                })
            }
        }
        menu.addItem(ActionMenuItem("Duplizieren", symbol: "plus.square.on.square") { model.duplicate(ids) })
        menu.addItem(NSMenu.submenuItem("Anheften an", symbol: "pin", menu: model.pinboards.pinMenu(for: ids)))
        if items.contains(where: \.isPinned) {
            menu.addItem(ActionMenuItem("Vom Pinboard lösen", symbol: "pin.slash") { model.pinboards.unpin(ids) })
        }
        if single, model.showsSearchResults {
            // ⌘G shows next to the list that ⌘G itself jumps to (`homeList`).
            let home = model.homeList(of: first)
            if first.inHistory {
                menu.addItem(ActionMenuItem("Im Verlauf zeigen", symbol: "clock", keyEquivalent: home == .history ? "g" : "") {
                    model.search.reveal(first, in: .history)
                })
            }
            if let boardID = first.pinboardID, let board = store.pinboard(boardID) {
                let list = ItemList.pinboard(boardID)
                menu.addItem(ActionMenuItem("In „\(board.name)“ zeigen", symbol: "pin", keyEquivalent: home == list ? "g" : "") {
                    model.search.reveal(first, in: list)
                })
            }
        }
        menu.addItem(.separator())

        let shareItems = model.shareObjects(for: items)
        if !shareItems.isEmpty {
            let share = NSSharingServicePicker(items: shareItems).standardShareMenuItem
            share.title = "Teilen"
            menu.addItem(share)
            menu.addItem(.separator())
        }
        menu.addItem(ActionMenuItem("Löschen", symbol: "trash", keyEquivalent: "\u{8}", modifiers: []) {
            if ids.count > 1 {
                model.prompt = .confirmDelete(ids)
            } else {
                model.performDelete(ids)
            }
        })
        return menu
    }

    /// Apps that can open the link or the (first) file, default app first.
    private func openWithMenu(for item: ClipItem) -> NSMenu? {
        guard let url = model.openableURLs(for: item).first else { return nil }
        let workspace = NSWorkspace.shared
        let defaultApp = workspace.urlForApplication(toOpen: url)
        var apps = workspace.urlsForApplications(toOpen: url)
        apps.sort { lhs, rhs in
            if lhs == defaultApp { return true }
            if rhs == defaultApp { return false }
            return displayName(lhs).localizedCaseInsensitiveCompare(displayName(rhs)) == .orderedAscending
        }
        guard !apps.isEmpty else { return nil }
        let menu = NSMenu()
        for appURL in apps.prefix(20) {
            let title = displayName(appURL) + (appURL == defaultApp ? " (Standard)" : "")
            let entry = ActionMenuItem(title) { model.open(item, withApplicationAt: appURL) }
            let icon = workspace.icon(forFile: appURL.path)
            icon.size = NSSize(width: 16, height: 16)
            entry.image = icon
            menu.addItem(entry)
            if appURL == defaultApp, apps.count > 1 { menu.addItem(.separator()) }
        }
        return menu
    }

    private func displayName(_ appURL: URL) -> String {
        FileManager.default.displayName(atPath: appURL.path).replacingOccurrences(of: ".app", with: "")
    }
}
