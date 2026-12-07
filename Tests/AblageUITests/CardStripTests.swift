import AppKit
import SwiftUI
import Testing
@testable import AblageCore
@testable import AblageUI

/// Scrolling the card strip keeps the side padding.
@Suite("Kartenleiste: Scrollen")
@MainActor
struct CardStripTests {
    private let ids = (0..<5).map { _ in ItemID() }

    private func target(_ index: Int, _ placement: AblageUI.ScrollTarget.Placement) -> AblageUI.ScrollTarget {
        AblageUI.ScrollTarget(id: ids[index], token: 1, placement: placement)
    }

    @Test func firstAndLastCardScrollToTheEndOfTheStrip() {
        #expect(StripScroll(target: target(0, .start), ids: ids) == .leadingEdge)
        #expect(StripScroll(target: target(0, .nearest), ids: ids) == .leadingEdge)
        // ⌘↓ and → onto the last card: the strip end, not a minimal scroll flush to the edge.
        #expect(StripScroll(target: target(4, .nearest), ids: ids) == .trailingEdge)
        #expect(StripScroll(target: target(4, .center), ids: ids) == .trailingEdge)
    }

    @Test func otherCardsScrollMinimallyOrToTheCentre() {
        #expect(StripScroll(target: target(2, .nearest), ids: ids) == .item(ids[2], anchor: nil))
        #expect(StripScroll(target: target(3, .center), ids: ids) == .item(ids[3], anchor: .center))
    }

    @Test func cardMarginsKeepTheSelectionOutlineVisible() {
        for height in [PanelMetrics.defaultHeight, 170, 120] {
            let metrics = PanelMetrics(height: height)
            // Gap between two cards and padding at both ends stay as before.
            #expect(2 * metrics.slotPadding == metrics.spacing)
            #expect(metrics.stripEdgePadding + metrics.slotPadding == metrics.sidePadding)
            #expect(metrics.stripEdgePadding >= 0)
            // A card scrolled flush to the edge still shows its whole outline (3 pt line at the outset).
            #expect(metrics.slotPadding > metrics.selectionOutset)
        }
    }
}
