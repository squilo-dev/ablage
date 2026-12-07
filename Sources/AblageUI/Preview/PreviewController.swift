import AblageCore
import AppKit
import Observation

/// The large preview above the panel (Space, SPEC §7).
///
/// The shell calls `show(items:selectedIndex:)` on Space, `close()` on Esc/Space/hide, and
/// `panelSelectionDidChange()` whenever the selection or the store changes, so the preview follows ←/→.
///
/// Keys: the panel keeps keyboard focus, so Space, Esc and ←/→ reach `PanelModel` as usual. When a view in the
/// preview took focus (text selection, web page), keys are routed back to the panel; ⌘C and ⌘A act on the
/// selection of a focused text view or web page, and a focused field of a web page keeps every key except Esc.
/// ⌘+ / ⌘− / ⌘0 zoom images.
@MainActor
@Observable
public final class PreviewController {
    @ObservationIgnored public let context: AppContext
    @ObservationIgnored public weak var panel: PanelModel?
    /// Set by the app shell. A link without metadata is fetched on demand when it is previewed.
    @ObservationIgnored public weak var linkMetadata: LinkMetadataService?
    public private(set) var isVisible = false
    public private(set) var items: [ClipItem] = []
    public private(set) var selectedIndex = 0
    /// Loaded content of `current`; nil while loading.
    private(set) var payload: PreviewPayload?
    let zoom = PreviewZoom()

    @ObservationIgnored var window: PreviewWindowController?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var loadedKey: ContentKey?
    @ObservationIgnored private var keyMonitor: Any?

    /// What a loaded payload depends on.
    private struct ContentKey: Equatable {
        var id: ItemID
        var kind: ItemKind
        var updatedAt: Date
        var linkFetchedAt: Date?

        init(_ item: ClipItem) {
            id = item.id
            kind = item.kind
            updatedAt = item.updatedAt
            linkFetchedAt = item.linkFetchedAt
        }
    }

    public init(context: AppContext) {
        self.context = context
    }

    /// The item shown.
    public var current: ClipItem? {
        items.indices.contains(selectedIndex) ? items[selectedIndex] : nil
    }

    /// Embedded web pages for links: only with "Linkvorschauen laden" and never in snapshots.
    var showsLivePages: Bool { context.preferences.linkPreviews && !context.isSnapshot }

    // MARK: Showing

    public func show(items: [ClipItem], selectedIndex: Int) {
        guard !items.isEmpty else { return close() }
        update(items: items, selectedIndex: selectedIndex)
        isVisible = true
        loadCurrent()
        presentWindow()
        installKeyMonitor()
    }

    public func close() {
        let wasKey = window?.isKey == true
        isVisible = false
        loadTask?.cancel()
        loadTask = nil
        loadedKey = nil
        payload = nil
        items = []
        selectedIndex = 0
        removeKeyMonitor()
        window?.hide()
        if wasKey { focusPanel() }
    }

    /// Follows the panel selection while the preview is open.
    public func panelSelectionDidChange() {
        guard isVisible, let panel else { return }
        let ids = panel.orderedSelection
        // The same selection (store change, stepping through it): keep the items read before and take newer copies
        // the panel holds, so a large selection (⌘A) is read from the store once, not on every change.
        let selected = ids.elementsEqual(items.lazy.map(\.id))
            ? items.map { panel.item($0.id) ?? $0 }
            : panel.selectedItems
        guard !selected.isEmpty else { return close() }
        let index = panel.cursor.flatMap { id in selected.firstIndex { $0.id == id } } ?? 0
        update(items: selected, selectedIndex: index)
        loadCurrent()
        presentWindow()
    }

    /// Waits until the content of the current item is loaded (snapshots, tests).
    func waitUntilLoaded() async {
        while let task = loadTask {
            await task.value
            if loadTask == task { break }
        }
    }

    private func update(items newItems: [ClipItem], selectedIndex newIndex: Int) {
        let index = min(max(newIndex, 0), newItems.count - 1)
        if newItems != items { items = newItems }
        if index != selectedIndex { selectedIndex = index }
    }

    private func loadCurrent() {
        guard let item = current else { return }
        let key = ContentKey(item)
        guard key != loadedKey else { return }
        if loadedKey?.id != item.id {
            // Another item: start empty. The same item (metadata arrived) keeps its content until reloaded.
            payload = nil
            zoom.reset()
        }
        loadedKey = key
        loadTask?.cancel()
        let context = context
        loadTask = Task { [weak self] in
            let loaded = await PreviewLoader.load(item, context: context)
            guard let self, !Task.isCancelled, self.loadedKey == key else { return }
            self.payload = loaded
        }
        if item.kind == .link { linkMetadata?.fetchIfNeeded(item) }
    }

    // MARK: Actions

    /// "Öffnen": link in the browser, file in its app, image in the default image app.
    func open(_ item: ClipItem) {
        guard !context.isSnapshot, let panel else { return }
        if !panel.open(item) { NSSound.beep() }
    }

    func open(fileAt url: URL) {
        guard !context.isSnapshot else { return }
        NSWorkspace.shared.open(url)
    }

    func revealInFinder(_ item: ClipItem) {
        guard !context.isSnapshot, !item.fileURLs.isEmpty else { return }
        close()
        panel?.revealInFinder(item)
    }

    /// Copy buttons of the colour preview: plain text to Ablage's pasteboard with the own-write marker of `item`,
    /// so the monitor counts it as a copy of that item (no new item, the preview stays on it).
    func copyToPasteboard(_ string: String, of item: ClipItem) {
        let content = PasteboardSnapshot.Item(representations: [
            .init(type: PasteboardTypes.utf8PlainText, data: Data(string.utf8)),
        ])
        guard PasteboardWriter.write([content], markerIDs: [item.id], to: context.pasteService.pasteboard) != nil else {
            return NSSound.beep()
        }
        context.sounds.play(.copy)
    }

    // MARK: Window

    private func presentWindow() {
        guard isVisible, !context.isSnapshot, let item = current else { return }
        let window = self.window ?? PreviewWindowController(controller: self)
        self.window = window
        let panelWindow = NSApp.windows.first { $0 is AblagePanel && $0.isVisible }
        let screen = panelWindow?.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let ideal = PreviewLayout.idealSize(for: item, scale: screen?.backingScaleFactor ?? 2)
        let frame = PreviewLayout.frame(ideal: ideal, visible: visible, panel: panelWindow?.frame)
        window.show(frame: frame, sharing: context.preferences.windowSharingType)
    }

    /// "Bei Bildschirmfreigabe anzeigen" changed: an open preview follows at once.
    public func applySharingType() {
        window?.window.sharingType = context.preferences.windowSharingType
    }

    /// Gives the keyboard back to the panel (after a click into the preview took it).
    private func focusPanel() {
        guard !context.isSnapshot,
              let panelWindow = NSApp.windows.first(where: { $0 is AblagePanel && $0.isVisible }) else { return }
        panelWindow.makeKey()
        panel?.focusStrip()
    }

    // MARK: Keys

    private func installKeyMonitor() {
        guard keyMonitor == nil, !context.isSnapshot else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handleKey(event) ?? false }
            return handled ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Returns true when the key was handled here.
    func handleKey(_ event: NSEvent) -> Bool {
        guard isVisible else { return false }
        let inPreview = event.window != nil && event.window === window?.window
        let inPanel = event.window is AblagePanel
        guard inPreview || inPanel else { return false }

        if case .some(.image) = payload,
           let command = PreviewZoom.command(keyCode: event.keyCode, modifiers: event.modifierFlags,
                                             characters: event.charactersIgnoringModifiers) {
            zoom.perform(command)
            return true
        }
        guard inPreview else { return false }
        return handleFocusedKey(event, focus: PreviewFocus(responder: event.window?.firstResponder))
    }

    /// A key typed while a view of the preview window has focus. Returns true when it was handled here.
    func handleFocusedKey(_ event: NSEvent, focus: PreviewFocus) -> Bool {
        guard let panel else { return false }
        let action = PreviewKeyAction.of(
            keyCode: event.keyCode, modifiers: event.modifierFlags, characters: event.charactersIgnoringModifiers,
            focus: focus.kind, composing: focus.isComposing
        )
        switch action {
        case .keep:
            return false
        case .copy:
            NSApp.sendAction(#selector(NSText.copy(_:)), to: focus.view, from: nil)
            return true
        case .selectAll:
            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: focus.view, from: nil)
            return true
        case .panel:
            break
        }
        let prefs = context.preferences
        let keyContext = PanelKeyContext(
            textFocus: .none,
            openPanel: prefs.openPanelShortcut,
            nextList: prefs.nextListShortcut,
            previousList: prefs.previousListShortcut
        )
        guard let command = PanelKeyRouter.command(for: event, context: keyContext) else { return false }
        if event.isARepeat, !PanelKeyRouter.acceptsRepeat(command) { return true }
        focusPanel()
        panel.perform(command)
        return true
    }
}
