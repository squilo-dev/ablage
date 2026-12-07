import AblageCore
import SwiftUI

/// The list tabs in the panel toolbar (centre slot): "Verlauf" and the pinboards.
///
/// Click selects, double-click renames inline, right-click opens Umbenennen / Bearbeiten… / Löschen…,
/// dragging a pinboard tab sideways reorders it, cards dropped on a pinboard tab are pinned there.
/// With many pinboards the tabs scroll instead of running into the search field.
struct PinboardTabsView: View {
    var controller: PinboardController
    var panel: PanelModel
    var compact: Bool
    /// Current width of the search field; it grows with its filter tokens.
    var searchFieldWidth: CGFloat = 300

    /// Room kept free for the search field (left) and the buttons (right) of the centred toolbar.
    static let reservedWidth: CGFloat = 630

    /// The tabs are centred, so the free room on each side must cover the wider of the two side slots.
    static func reservedWidth(searchFieldWidth: CGFloat) -> CGFloat {
        max(reservedWidth, 2 * (searchFieldWidth + 15))
    }

    var body: some View {
        CappedWidthLayout(reserved: Self.reservedWidth(searchFieldWidth: searchFieldWidth)) {
            ViewThatFits(in: .horizontal) {
                row
                scrollingRow
            }
        }
    }

    /// Too many tabs: they scroll, fade out at the edges, and the shown list scrolls into view (⌘←/⌘→).
    private var scrollingRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                row.padding(.horizontal, Self.fadeWidth)
            }
            .scrollIndicators(.never)
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Self.fadeWidth)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Self.fadeWidth)
                }
            }
            .onAppear { proxy.scrollTo(panel.list, anchor: .center) }
            .onChange(of: panel.list) { _, list in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(list, anchor: .center) }
            }
        }
    }

    static let fadeWidth: CGFloat = 14

    private var row: some View {
        HStack(spacing: PinboardController.tabSpacing) {
            ForEach(controller.lists, id: \.self) { list in
                tab(for: list)
            }
        }
    }

    @ViewBuilder
    private func tab(for list: ItemList) -> some View {
        let board = list.pinboardID.flatMap { controller.store.pinboard($0) }
        let isLifted = board != nil && controller.tabDrag?.id == board?.id
        let isRenaming = board != nil && controller.renamingID == board?.id
        PinboardTab(
            title: controller.title(of: list),
            color: board?.color,
            isSelected: !panel.showsSearchResults && panel.list == list,
            isDropTarget: controller.dropTarget == list,
            isLifted: isLifted,
            compact: compact,
            editor: board.flatMap { board in
                isRenaming ? AnyView(PinboardRenameField(board: board, controller: controller, compact: compact)) : nil
            }
        )
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if let id = board?.id { controller.tabWidths[id] = width }
        }
        .overlay {
            if !isRenaming {
                PinboardTabInteraction(list: list, controller: controller)
            }
        }
        .offset(x: board.map { controller.tabOffset($0.id) } ?? 0)
        .animation(isLifted ? nil : .easeOut(duration: 0.15), value: controller.tabDrag)
        .zIndex(isLifted ? 1 : 0)
        .id(list)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(!panel.showsSearchResults && panel.list == list ? .isSelected : [])
    }
}

/// One tab: colour dot and name (or the inline rename field).
struct PinboardTab: View {
    var title: String
    var color: PinboardColor?
    var isSelected: Bool
    var isDropTarget = false
    var isLifted = false
    var compact: Bool
    /// Replaces the name while renaming.
    var editor: AnyView?

    var body: some View {
        HStack(spacing: 6) {
            if let color {
                Circle().fill(color.color).frame(width: 8, height: 8)
            }
            if let editor {
                editor
            } else {
                label
            }
        }
        .padding(.horizontal, compact ? 10 : 12)
        .frame(height: compact ? 26 : 30)
        .background { background }
        .contentShape(.capsule)
    }

    private var label: some View {
        CappedWidthLayout(maximum: 180) {
            Text(title)
                .font(compact ? .callout : .body)
                .fontWeight(isSelected ? .semibold : .regular)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    @ViewBuilder
    private var background: some View {
        if editor != nil {
            Capsule()
                .fill(Color(nsColor: .textBackgroundColor))
                .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 2))
        } else if isDropTarget {
            Capsule()
                .fill((color?.color ?? .accentColor).opacity(0.22))
                .overlay(Capsule().strokeBorder(color?.color ?? .accentColor, lineWidth: 2))
        } else if isLifted {
            Capsule()
                .fill(Color(nsColor: .windowBackgroundColor))
                .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
        } else if isSelected {
            Capsule().fill(.primary.opacity(0.1))
        }
    }
}

/// Inline rename of a tab (double-click): Return saves, Esc cancels, clicking elsewhere or closing the panel saves.
/// The typed name lives in `PinboardController.renameText`.
struct PinboardRenameField: View {
    var board: Pinboard
    var controller: PinboardController
    var compact: Bool
    @ViewState private var textWidth: CGFloat = 0
    @FocusState private var focused: Bool

    var body: some View {
        let font = (compact ? Font.callout : Font.body).weight(.semibold)
        let text = controller.renameText
        TextField("Name", text: textBinding)
            .textFieldStyle(.plain)
            .focusEffectDisabled()
            .font(font)
            .frame(width: min(max(textWidth + 8, 50), 180))
            .background {
                Text(text.isEmpty ? "Name" : text)
                    .font(font)
                    .fixedSize()
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
            }
            .focused($focused)
            .onSubmit { controller.commitRename(board.id, name: controller.renameText) }
            .onAppear { focused = true }
            .onChange(of: focused) { _, isFocused in
                if !isFocused, controller.renamingID == board.id {
                    controller.commitRename(board.id, name: controller.renameText)
                }
            }
    }

    private var textBinding: Binding<String> {
        Binding(
            get: { controller.renameText },
            set: { controller.renameText = String($0.prefix(PinboardController.maximumNameLength)) }
        )
    }
}

/// Places one child, at most `maximum` wide and leaving `reserved` of the proposed width free; centred.
/// Unlike `.frame(maxWidth:)` it never grows a short child.
struct CappedWidthLayout: Layout {
    var maximum: CGFloat = .infinity
    var reserved: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let limit = limit(for: proposal.width)
        let size = child.sizeThatFits(ProposedViewSize(width: limit, height: proposal.height))
        return CGSize(width: limit.map { min(size.width, $0) } ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }

    private func limit(for proposed: CGFloat?) -> CGFloat? {
        let available = proposed.map { max($0 - reserved, 120) }
        switch (available, maximum.isFinite) {
        case (let available?, true): return min(available, maximum)
        case (let available?, false): return available
        case (nil, true): return maximum
        case (nil, false): return nil
        }
    }
}
