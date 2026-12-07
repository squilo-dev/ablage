import AblageCore
import AppKit
import UniformTypeIdentifiers

/// Panel actions that the shell owns (SPEC §5): paste, copy, open, delete, undo, duplicate, pause.
extension PanelModel {
    // MARK: Paste

    /// ↩ / double-click / "Einfügen in <App>". Shows the Accessibility prompt when direct paste is not possible.
    public func paste(_ ids: [ItemID], plainText: Bool) {
        guard !ids.isEmpty else { return NSSound.beep() }
        let prefs = context.preferences
        let plain = plainText || prefs.alwaysPlainText
        if prefs.pasteMode == .activeApp,
           !context.pasteService.isAccessibilityTrusted(),
           !prefs.accessibilityPromptSuppressed {
            prompt = .accessibility(appName: targetApp?.name, ids: ids, plainText: plain)
            return
        }
        performPaste(ids, plainText: plain, mode: prefs.pasteMode)
    }

    public func pasteSelection(plainText: Bool) {
        paste(orderedSelection, plainText: plainText)
    }

    func performPaste(_ ids: [ItemID], plainText: Bool, mode: PasteMode) {
        prompt = nil
        guard !context.isSnapshot else { return }
        host?.hidePanel()
        let service = context.pasteService
        let sounds = context.sounds
        Task { @MainActor in
            switch await service.paste(ids, plainText: plainText, mode: mode) {
            case .pasted, .copied, .needsAccessibility: sounds.play(.paste)
            case .failed: NSSound.beep()
            }
        }
    }

    public enum AccessibilityChoice: Sendable {
        /// "Bedienungshilfen erlauben": system dialog, content goes to the clipboard.
        case allowAccess
        /// "Nicht jetzt, in die Zwischenablage kopieren".
        case copyOnly
        /// "Nicht mehr fragen": copy now and from now on without asking.
        case neverAsk
    }

    public func resolveAccessibilityPrompt(_ choice: AccessibilityChoice) {
        guard case .accessibility(_, let ids, let plainText) = prompt else { return }
        switch choice {
        case .allowAccess:
            if !context.isSnapshot { DirectPaste.requestTrust(prompt: true) }
        case .copyOnly:
            break
        case .neverAsk:
            context.preferences.accessibilityPromptSuppressed = true
        }
        performPaste(ids, plainText: plainText, mode: .clipboard)
    }

    /// ⌘C: copy only, panel closes.
    public func copySelection() {
        let ids = orderedSelection
        guard !ids.isEmpty, !context.isSnapshot else { return }
        if context.pasteService.copy(ids) {
            context.sounds.play(.copy)
            host?.hidePanel()
        } else {
            NSSound.beep()
        }
    }

    // MARK: Open

    /// ⌘O: links in the browser, files in their default app, images in the default image app.
    public func openSelection() {
        var opened = false
        for item in selectedItems { opened = open(item) || opened }
        if opened { host?.hidePanel() } else { NSSound.beep() }
    }

    @discardableResult
    public func open(_ item: ClipItem) -> Bool {
        guard !context.isSnapshot else { return false }
        let urls = openableURLs(for: item)
        guard !urls.isEmpty else { return false }
        for url in urls { NSWorkspace.shared.open(url) }
        return true
    }

    /// "Öffnen mit ▸".
    public func open(_ item: ClipItem, withApplicationAt appURL: URL) {
        let urls = openableURLs(for: item)
        guard !urls.isEmpty, !context.isSnapshot else { return }
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
        host?.hidePanel()
    }

    /// What ⌘O opens for an item: the link, the files, or the image as a temporary file.
    public func openableURLs(for item: ClipItem) -> [URL] {
        switch item.kind {
        case .link: return item.url.map { [$0] } ?? []
        case .file: return item.fileURLs
        case .image: return DragFiles.imageFile(for: item, store: store).map { [$0] } ?? []
        case .text, .color: return []
        }
    }

    /// "Im Finder zeigen".
    public func revealInFinder(_ item: ClipItem) {
        guard !item.fileURLs.isEmpty, !context.isSnapshot else { return }
        NSWorkspace.shared.activateFileViewerSelecting(item.fileURLs)
        host?.hidePanel()
    }

    // MARK: Delete and undo

    /// ⌫: deletes the selection, asks first when more than one item is selected.
    public func requestDeleteSelection() {
        let ids = orderedSelection
        guard !ids.isEmpty else { return }
        if ids.count > 1 {
            prompt = .confirmDelete(ids)
        } else {
            performDelete(ids)
        }
    }

    public func confirmDelete() {
        guard case .confirmDelete(let ids) = prompt else { return }
        prompt = nil
        performDelete(ids)
    }

    /// Deletes as seen from the current list (history: pinned items stay on their pinboard; pinboard: items
    /// that are also in the history stay there). Search results are deleted from every list.
    public func performDelete(_ ids: [ItemID]) {
        do {
            try store.delete(ids, from: showsSearchResults ? nil : list)
            reload()
        } catch {
            NSSound.beep()
        }
    }

    /// ⌘Z: restores the last deletion and selects the restored items.
    public func undoDelete() {
        guard store.canUndoDeletion else { return NSSound.beep() }
        do {
            let restored = try store.undoLastDeletion()
            // The last token can expire between the check above and the undo: nothing restored.
            guard !restored.isEmpty else { return NSSound.beep() }
            reload()
            let visible = restored.filter(ids.contains)
            if let first = visible.first {
                select(first)
                for id in visible.dropFirst() { click(id, mode: .toggle) }
            }
        } catch {
            NSSound.beep()
        }
    }

    // MARK: Other

    /// "Duplizieren": a copy of each item in the current list, placed at the front.
    public func duplicate(_ ids: [ItemID]) {
        let sources = store.items(ids)
        let target = showsSearchResults ? ItemList.history : list
        Task { @MainActor in
            for item in sources.reversed() {
                guard let snapshot = store.snapshot(of: item.id) else { continue }
                let options = InsertOptions(
                    source: item.sourceApp, title: item.title,
                    inHistory: target == .history, pinboardID: target.pinboardID, deduplicate: false
                )
                _ = try? await store.insert(snapshot, options: options)
            }
            reload()
        }
    }

    /// ⌘T: pause until resumed, or resume.
    public func togglePause() {
        if context.pause.isPaused {
            context.pause.resume()
        } else {
            context.pause.pause(for: .untilResumed)
        }
    }

    /// Objects for the share menu: URLs for links and files, a file for images, text otherwise.
    public func shareObjects(for items: [ClipItem]) -> [Any] {
        items.flatMap { item -> [Any] in
            switch item.kind {
            case .link: return item.url.map { [$0 as NSURL] } ?? []
            case .file: return item.fileURLs.map { $0 as NSURL }
            case .image: return DragFiles.imageFile(for: item, store: store).map { [$0 as NSURL] } ?? []
            case .text, .color: return [store.plainText(of: item) as NSString]
            }
        }
    }

    /// The list an item lives in, for ⌘G: the current list if it contains the item, else the history, else its pinboard.
    public func homeList(of item: ClipItem) -> ItemList? {
        if item.belongs(to: list) { return list }
        if item.inHistory { return .history }
        return item.pinboardID.map(ItemList.pinboard)
    }
}
