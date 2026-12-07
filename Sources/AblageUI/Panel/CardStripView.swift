import AblageCore
import SwiftUI

/// The horizontal card strip: lazy, newest first, scrolls the selection into view.
struct CardStripView: View {
    var model: PanelModel
    var metrics: PanelMetrics
    @ViewState private var position = ScrollPosition(idType: ItemID.self)

    var body: some View {
        GeometryReader { geometry in
            let size = metrics.cardSize(stripHeight: geometry.size.height)
            if model.ids.isEmpty {
                EmptyStateView(kind: emptyKind, compact: metrics.isCompact)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.horizontal) {
                    // Half the gap on each side belongs to the card, so scrolling a card into view keeps it (and its
                    // selection outline) clear of the strip edge.
                    LazyHStack(spacing: 0) {
                        ForEach(model.ids, id: \.self) { id in
                            CardSlot(model: model, id: id, size: size, metrics: metrics)
                                .padding(.horizontal, metrics.slotPadding)
                                .onAppear { model.ensureLoaded(index: model.position(of: id)) }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, metrics.stripEdgePadding)
                    .padding(.top, metrics.stripTop)
                    .padding(.bottom, metrics.stripBottom)
                }
                .scrollIndicators(.never)
                .scrollPosition($position)
                .onChange(of: model.scrollTarget) { _, target in
                    guard let target else { return }
                    withAnimation(.easeOut(duration: 0.18)) { scroll(to: target) }
                }
                .onAppear {
                    if let target = model.scrollTarget { scroll(to: target) }
                }
            }
        }
    }

    private func scroll(to target: ScrollTarget) {
        switch StripScroll(target: target, ids: model.ids) {
        case .leadingEdge: position.scrollTo(edge: .leading)
        case .trailingEdge: position.scrollTo(edge: .trailing)
        case .item(let id, let anchor): position.scrollTo(id: id, anchor: anchor)
        }
    }

    private var emptyKind: EmptyStateView.Kind {
        if model.showsSearchResults { return .search }
        return model.list == .history ? .history : .pinboard
    }
}

/// How the strip scrolls to a target. The first and last card scroll to the end of the strip, so they keep the
/// full side padding (a minimal scroll would stop at the card's own margin).
enum StripScroll: Equatable {
    case leadingEdge
    case trailingEdge
    /// `anchor` nil: minimal scroll that makes the card visible.
    case item(ItemID, anchor: UnitPoint?)

    init(target: ScrollTarget, ids: [ItemID]) {
        if target.placement == .start || target.id == ids.first {
            self = .leadingEdge
        } else if target.id == ids.last {
            self = .trailingEdge
        } else {
            self = .item(target.id, anchor: target.placement == .center ? .center : nil)
        }
    }
}

/// One position in the strip: the card, or a placeholder until its page is loaded.
struct CardSlot: View {
    var model: PanelModel
    var id: ItemID
    var size: CGSize
    var metrics: PanelMetrics

    var body: some View {
        if let item = model.item(id) {
            CardView(
                item: item,
                model: model,
                size: size,
                metrics: metrics,
                isSelected: model.selection.contains(id),
                highlight: model.search.highlightTerms(for: item)
            )
            .modifier(PinboardReorderDropModifier(controller: model.pinboards, list: model.list, itemID: id))
        } else {
            // Also when a visible card's page was dropped from memory: it loads again.
            RoundedRectangle(cornerRadius: metrics.cornerRadius, style: .continuous)
                .fill(.primary.opacity(0.06))
                .frame(width: size.width, height: size.height)
                .onAppear { model.ensureLoaded(index: model.position(of: id)) }
        }
    }
}

/// "Verlauf ist leer", "Pinboard ist leer", "Nichts gefunden" (SPEC §5).
struct EmptyStateView: View {
    enum Kind { case history, pinboard, search }
    var kind: Kind
    var compact: Bool

    var body: some View {
        VStack(spacing: compact ? 4 : 8) {
            Image(systemName: symbol)
                .font(.system(size: compact ? 22 : 30, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(compact ? .headline : .title3.weight(.semibold))
                .foregroundStyle(.secondary)
            if let subtitle, !compact {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            }
        }
        .multilineTextAlignment(.center)
    }

    private var symbol: String {
        switch kind {
        case .history: "tray"
        case .pinboard: "pin"
        case .search: "magnifyingglass"
        }
    }

    private var title: String {
        switch kind {
        case .history: "Verlauf ist leer"
        case .pinboard: "Pinboard ist leer"
        case .search: "Nichts gefunden"
        }
    }

    private var subtitle: String? {
        switch kind {
        case .history: "Kopierte Inhalte erscheinen hier."
        case .pinboard: "Einträge auf den Tab des Pinboards ziehen oder über „Anheften an“ hinzufügen."
        case .search: nil
        }
    }
}
