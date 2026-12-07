import AblageCore
import AppKit
import Observation

/// What the panel asks the app shell to do (window level).
@MainActor
public protocol PanelHost: AnyObject {
    func showPanel(list: ItemList?)
    func hidePanel()
    func openSettings(_ tab: SettingsTab)
    /// Live resize while dragging the top edge; `persist` at the end of the drag.
    func resizePanel(to height: CGFloat, persist: Bool)
}

/// A modal question shown inside the panel (keeps the panel non-activating, renders in snapshots).
public enum PanelPrompt: Equatable, Sendable {
    /// "3 Einträge löschen?"
    case confirmDelete([ItemID])
    /// "Direkt in <App> einfügen?" (Accessibility missing).
    case accessibility(appName: String?, ids: [ItemID], plainText: Bool)
}

public struct ScrollTarget: Equatable, Sendable {
    public enum Placement: Sendable {
        /// Scroll to the very beginning of the strip (first item, list switch, new copy).
        case start
        /// Minimal scroll that makes the item visible (keyboard navigation).
        case nearest
        /// Item in the middle (jump to an item, ⌘G).
        case center
    }

    public var id: ItemID
    public var token: Int
    public var placement: Placement
}

/// State of the main panel: current list, item ids (all) and loaded items (paged), selection, prompts.
///
/// Items are loaded lazily by id in pages of `pageSize`; `ids` always holds the full list (cheap), so
/// select all, ⌘↓ and scrolling work with 10 000 items. At most `maxLoadedPages` pages stay loaded (least recently
/// used goes first), hiding keeps only the first page. Store changes reload ids and refetch the loaded items.
@MainActor
@Observable
public final class PanelModel {
    @ObservationIgnored public let context: AppContext
    @ObservationIgnored public let search: SearchController
    @ObservationIgnored public let pinboards: PinboardController
    @ObservationIgnored public let preview: PreviewController
    @ObservationIgnored public let edit: EditController
    @ObservationIgnored public weak var host: PanelHost?

    /// The list shown when no search is active.
    public private(set) var list: ItemList = .history
    /// All item ids shown (list or search results), in display order.
    public private(set) var ids: [ItemID] = [] {
        didSet { positions = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first }) }
    }
    @ObservationIgnored private var positions: [ItemID: Int] = [:]
    /// Loaded items by id.
    public private(set) var items: [ItemID: ClipItem] = [:]
    public private(set) var selection: Set<ItemID> = []
    /// The item keyboard navigation starts from (last clicked or moved to).
    public private(set) var cursor: ItemID?
    public internal(set) var isVisible = false
    public var prompt: PanelPrompt? {
        // A new question takes the keyboard: ↩ and Esc answer it, letters do not reach a field behind it.
        didSet { if prompt != nil, oldValue == nil { search.isFieldFocused = false; focusStrip() } }
    }
    public private(set) var scrollTarget: ScrollTarget?
    /// The one clock for relative times (cards and preview), updated every `clockInterval` while the panel is visible.
    public private(set) var now: Date
    /// Increments when app icons or header colours change.
    public private(set) var appsVersion = 0
    /// The app that was frontmost when the panel opened: where "Einfügen" goes.
    public var targetApp: SourceApp?

    @ObservationIgnored private var anchor: ItemID?
    /// Loaded pages, least recently used first.
    @ObservationIgnored private var loadedPages: [Int] = []
    @ObservationIgnored private var changeTask: Task<Void, Never>?
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    @ObservationIgnored private var scrollToken = 0
    @ObservationIgnored private var needsReload = true
    /// Set after a copy while the panel was hidden: the next open shows the history.
    @ObservationIgnored var reopenOnHistory = false

    public static let pageSize = 60
    /// How far relative times may lag behind: "vor 4 Min." shows at most this late.
    public static let clockInterval: Duration = .seconds(10)
    /// Pages kept in `items`: the visible cards span at most two, plus the first page and the cursor's page.
    public static let maxLoadedPages = 6

    public init(context: AppContext) {
        self.context = context
        now = context.now()
        search = SearchController(context: context)
        pinboards = PinboardController(context: context)
        preview = PreviewController(context: context)
        edit = EditController(context: context)
        search.panel = self
        pinboards.panel = self
        preview.panel = self
        edit.panel = self
        list = validated(context.preferences.lastList)
    }

    var store: ItemStore { context.store }

    /// Set by the window controller: gives keyboard focus back to the card strip.
    @ObservationIgnored var onFocusStrip: (() -> Void)?

    /// Keyboard focus to the card strip (leaves the search field or another text field).
    public func focusStrip() { onFocusStrip?() }

    /// Subscribes to store changes. Call once.
    public func start() {
        guard changeTask == nil else { return }
        let stream = store.changes()
        changeTask = Task { [weak self] in
            for await change in stream {
                self?.storeDidChange(change)
            }
        }
    }

    public func stop() {
        changeTask?.cancel()
        changeTask = nil
        clockTask?.cancel()
        clockTask = nil
    }

    // MARK: Data

    /// True when the strip shows search results instead of `list`.
    public var showsSearchResults: Bool { search.showsResults }

    public func item(_ id: ItemID) -> ClipItem? { items[id] }

    /// Index of an item in `ids` (-1 when not shown).
    public func position(of id: ItemID) -> Int { positions[id] ?? -1 }

    /// Reloads ids (list or search results), refetches loaded items, keeps or repairs the selection.
    public func reload() {
        needsReload = false
        let oldIndex = cursor.flatMap { positions[$0] }
        let oldIDs = ids
        let usedPages = loadedPages
        ids = showsSearchResults ? search.resultIDs() : store.itemIDs(in: list)
        let present = Set(ids)
        var fresh: [ItemID: ClipItem] = [:]
        for item in store.items(items.keys.filter(present.contains)) { fresh[item.id] = item }
        items = fresh
        loadedPages = []
        // The pages in use stay loaded where their items are now (a new copy shifts every position by one).
        for page in usedPages {
            let range = Self.range(of: page, count: oldIDs.count)
            let moved = Set(oldIDs[range].compactMap { positions[$0].map { $0 / Self.pageSize } })
            for newPage in moved.sorted() { loadPage(newPage) }
        }
        loadPage(0)
        if let oldIndex { ensureLoaded(index: min(oldIndex, max(ids.count - 1, 0))) }
        dropItemsOutsideLoadedPages()

        selection.formIntersection(present)
        if let cursor, !present.contains(cursor) { self.cursor = nil }
        if let anchor, !present.contains(anchor) { self.anchor = nil }
        if selection.isEmpty, !ids.isEmpty {
            let index = min(oldIndex ?? 0, ids.count - 1)
            setSingleSelection(ids[index])
        } else if cursor == nil {
            cursor = ids.first(where: selection.contains)
        }
    }

    /// Loads the page that contains `index` (and the next one near the end of a page).
    public func ensureLoaded(index: Int) {
        guard index >= 0, index < ids.count else { return }
        let page = index / Self.pageSize
        loadPage(page)
        if index % Self.pageSize > Self.pageSize - 20 { loadPage(page + 1) }
    }

    /// Loads a page (or marks it as just used) and drops the least recently used pages beyond `maxLoadedPages`.
    private func loadPage(_ page: Int) {
        let range = Self.range(of: page, count: ids.count)
        guard !range.isEmpty else { return }
        if let used = loadedPages.firstIndex(of: page) {
            loadedPages.append(loadedPages.remove(at: used))
            return
        }
        loadedPages.append(page)
        let missing = ids[range].filter { items[$0] == nil }
        var loaded = items
        if !missing.isEmpty { for item in store.items(missing) { loaded[item.id] = item } }
        if loadedPages.count > Self.maxLoadedPages {
            for old in loadedPages.prefix(loadedPages.count - Self.maxLoadedPages) {
                for id in ids[Self.range(of: old, count: ids.count)] { loaded[id] = nil }
            }
            loadedPages.removeFirst(loadedPages.count - Self.maxLoadedPages)
        }
        if !missing.isEmpty || loaded.count != items.count { items = loaded }
    }

    /// Keeps only the items of loaded pages (after a reload items can sit outside them).
    private func dropItemsOutsideLoadedPages() {
        let pages = Set(loadedPages)
        let kept = items.filter { id, _ in positions[id].map { pages.contains($0 / Self.pageSize) } ?? false }
        if kept.count != items.count { items = kept }
    }

    /// Hidden panel: only the first page stays loaded, the next open shows it.
    private func releaseLoadedItems() {
        loadedPages = loadedPages.filter { $0 == 0 }
        dropItemsOutsideLoadedPages()
    }

    private static func range(of page: Int, count: Int) -> Range<Int> {
        let start = page * pageSize
        guard page >= 0, start < count else { return 0..<0 }
        return start..<min(start + pageSize, count)
    }

    private func refetch(_ changed: [ItemID]) {
        let loaded = changed.filter { items[$0] != nil }
        guard !loaded.isEmpty else { return }
        let fetched = store.items(loaded)
        for item in fetched { items[item.id] = item }
        for id in loaded where !fetched.contains(where: { $0.id == id }) { items[id] = nil }
    }

    private func storeDidChange(_ change: StoreChange) {
        switch change.kind {
        case .apps:
            context.images.invalidateAppIcons()
            appsVersion &+= 1
        case .updated:
            refetch(change.itemIDs)
            if showsSearchResults, isVisible { reload() }
        case .pinboards:
            if case .pinboard(let id) = list, store.pinboard(id) == nil { list = .history }
            reloadWhenVisible()
        default:
            reloadWhenVisible()
        }
        preview.panelSelectionDidChange()
    }

    private func reloadWhenVisible() {
        if isVisible { reload() } else { needsReload = true }
    }

    // MARK: Lists

    /// Switches the visible list (tabs, ⌘←/⌘→, ⌘G). Closes the search.
    public func show(list newList: ItemList, select id: ItemID? = nil) {
        if search.isActive { search.close(reload: false) }
        list = validated(newList)
        context.preferences.lastList = list
        reload()
        if let id, positions[id] != nil {
            select(id, leading: true)
        } else if let first = ids.first {
            setSingleSelection(first)
            requestScroll(to: first, leading: true)
        }
        preview.panelSelectionDidChange()
    }

    /// Shows an item in the list where it lives (⌘G, "Im Verlauf zeigen", "In <Pinboard> zeigen").
    public func reveal(_ id: ItemID, in target: ItemList) {
        show(list: target, select: id)
    }

    /// Called by the search controller whenever its query or activity changes.
    public func searchDidChange() {
        reload()
        if let first = ids.first, !selection.contains(first) || selection.count != 1 {
            setSingleSelection(first)
        }
        if let first = ids.first { requestScroll(to: first, leading: true) }
        preview.panelSelectionDidChange()
    }

    private func validated(_ list: ItemList) -> ItemList {
        if case .pinboard(let id) = list, store.pinboard(id) == nil { return .history }
        return list
    }

    // MARK: Showing and hiding

    /// Prepares the panel for opening: list (explicit, after a copy the history, else the last list),
    /// reload, first item selected.
    public func prepareForShow(list requested: ItemList? = nil, targetApp: SourceApp? = nil) {
        self.targetApp = targetApp
        prompt = nil
        edit.cancelRename()
        search.reset()
        list = validated(requested ?? (reopenOnHistory ? .history : context.preferences.lastList))
        reopenOnHistory = false
        now = context.now()
        reload()
        if let first = ids.first {
            setSingleSelection(first)
            requestScroll(to: first, leading: true)
        }
        isVisible = true
        startClock()
    }

    public func didHide() {
        isVisible = false
        clockTask?.cancel()
        clockTask = nil
        prompt = nil
        edit.commitPendingRename()
        preview.close()
        pinboards.dismiss()
        search.reset()
        context.preferences.lastList = list
        releaseLoadedItems()
    }

    /// A new copy was stored (new or de-duplicated). Selects it when the history is visible.
    public func didCapture(_ result: InsertResult) {
        guard isVisible else {
            reopenOnHistory = true
            needsReload = true
            return
        }
        guard !showsSearchResults, list == .history else { return }
        reload()
        select(result.item.id, leading: true)
    }

    private func startClock() {
        clockTask?.cancel()
        guard !context.isSnapshot else { return }
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.clockInterval)
                guard let self, !Task.isCancelled else { return }
                self.now = self.context.now()
            }
        }
    }

    // MARK: Selection

    public enum ClickMode: Sendable { case single, toggle, range }

    /// Mouse selection: click, ⌘-click (toggle), ⇧-click (range from the anchor).
    public func click(_ id: ItemID, mode: ClickMode) {
        switch mode {
        case .single:
            setSingleSelection(id)
        case .toggle:
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            cursor = id
            anchor = id
        case .range:
            guard let anchor, let from = positions[anchor], let to = positions[id] else {
                setSingleSelection(id)
                return
            }
            selection = Set(ids[min(from, to)...max(from, to)])
            cursor = id
        }
        preview.panelSelectionDidChange()
    }

    /// ←/→ (`extend` false) and ⇧←/⇧→ (`extend` true). While the preview shows several selected items,
    /// ←/→ step through them and keep the selection.
    public func move(by delta: Int, extend: Bool) {
        guard !ids.isEmpty else { return }
        if !extend, preview.isVisible, selection.count > 1 { return stepThroughSelection(by: delta) }
        let current = cursor.flatMap { positions[$0] } ?? (delta > 0 ? -1 : ids.count)
        let target = min(max(current + delta, 0), ids.count - 1)
        let id = ids[target]
        ensureLoaded(index: target)
        if extend, let anchor, let from = positions[anchor] {
            selection = Set(ids[min(from, target)...max(from, target)])
            cursor = id
        } else {
            setSingleSelection(id)
        }
        requestScroll(to: id, leading: false)
        preview.panelSelectionDidChange()
    }

    private func stepThroughSelection(by delta: Int) {
        let ordered = orderedSelection
        guard !ordered.isEmpty else { return }
        let current = cursor.flatMap { ordered.firstIndex(of: $0) } ?? 0
        let id = ordered[min(max(current + delta, 0), ordered.count - 1)]
        cursor = id
        if let index = positions[id] { ensureLoaded(index: index) }
        requestScroll(to: id, leading: false)
        preview.panelSelectionDidChange()
    }

    public func selectFirst() {
        guard let first = ids.first else { return }
        select(first, leading: true)
    }

    public func selectLast() {
        guard let last = ids.last else { return }
        ensureLoaded(index: ids.count - 1)
        select(last)
    }

    /// ⌘A: every item of the current list (or all search results).
    public func selectAll() {
        selection = Set(ids)
        anchor = ids.first
        if cursor == nil { cursor = ids.first }
        preview.panelSelectionDidChange()
    }

    /// Selects one item and scrolls it into view. `leading`: the first item scrolls to the start,
    /// others to the centre; otherwise the minimal scroll.
    public func select(_ id: ItemID, leading: Bool = false) {
        if let index = positions[id] { ensureLoaded(index: index) }
        setSingleSelection(id)
        requestScroll(to: id, leading: leading)
        preview.panelSelectionDidChange()
    }

    private func setSingleSelection(_ id: ItemID) {
        selection = [id]
        cursor = id
        anchor = id
    }

    /// Selected ids in display order (paste order, SPEC §5).
    public var orderedSelection: [ItemID] {
        guard selection.count > 1 else { return Array(selection) }
        return ids.filter(selection.contains)
    }

    /// The selected items in display order. Items outside the loaded pages are read for this call only
    /// (⌘A with 10 000 items must not stay in memory).
    public var selectedItems: [ClipItem] {
        let ordered = orderedSelection
        let missing = ordered.filter { items[$0] == nil }
        guard !missing.isEmpty else { return ordered.compactMap { items[$0] } }
        var fetched: [ItemID: ClipItem] = [:]
        for item in store.items(missing) { fetched[item.id] = item }
        return ordered.compactMap { items[$0] ?? fetched[$0] }
    }

    /// The single selected item (⌘G, rename, edit), or the cursor item for multi-selections.
    public var primarySelection: ClipItem? {
        let id = cursor.flatMap { selection.contains($0) ? $0 : nil } ?? orderedSelection.first
        guard let id else { return nil }
        return items[id] ?? store.item(id)
    }

    func requestScroll(to id: ItemID, leading: Bool) {
        let placement: ScrollTarget.Placement = id == ids.first ? .start : (leading ? .center : .nearest)
        scrollToken &+= 1
        scrollTarget = ScrollTarget(id: id, token: scrollToken, placement: placement)
    }

    /// Reloads if store changes arrived while the panel was hidden.
    func reloadIfNeeded() {
        if needsReload { reload() }
    }
}
