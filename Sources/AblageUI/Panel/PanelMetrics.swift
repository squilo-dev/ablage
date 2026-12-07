import CoreGraphics

/// Sizes of the panel layout for a given panel height. Below `compactThreshold` the compact layout is used
/// (slim header, no footer, wider cards).
public struct PanelMetrics: Equatable, Sendable {
    public var height: CGFloat

    public static let compactThreshold: CGFloat = 230
    public static let defaultHeight: CGFloat = 300
    /// Distance between the panel and the screen edges.
    public static let screenMargin: CGFloat = 8

    public init(height: CGFloat) {
        self.height = height
    }

    public var isCompact: Bool { height < Self.compactThreshold }
    var toolbarHeight: CGFloat { isCompact ? 42 : 52 }
    var stripTop: CGFloat { 6 }
    var stripBottom: CGFloat { isCompact ? 12 : 16 }
    var spacing: CGFloat { isCompact ? 12 : 16 }
    var sidePadding: CGFloat { isCompact ? 14 : 18 }
    /// Margin of each card in the strip (half the gap): a card scrolled into view keeps this distance to the edge.
    var slotPadding: CGFloat { spacing / 2 }
    /// Strip padding outside the first and last card's margins; together they make `sidePadding`.
    var stripEdgePadding: CGFloat { sidePadding - slotPadding }
    /// How far the selection outline reaches outside the card.
    var selectionOutset: CGFloat { 4.5 }
    var cornerRadius: CGFloat { isCompact ? 11 : 15 }
    var panelCornerRadius: CGFloat { isCompact ? 22 : 26 }
    var bodyFontSize: CGFloat { isCompact ? 11 : 12 }
    var footerHeight: CGFloat { isCompact ? 0 : 26 }

    func headerHeight(cardHeight: CGFloat) -> CGFloat {
        isCompact ? 26 : min(max(cardHeight * 0.22, 40), 58)
    }

    /// Card size for the height available to the strip.
    func cardSize(stripHeight: CGFloat) -> CGSize {
        let cardHeight = max(stripHeight - stripTop - stripBottom, 50)
        let width = isCompact ? cardHeight * 1.45 : min(cardHeight * 0.94, 340)
        return CGSize(width: width.rounded(), height: cardHeight.rounded())
    }
}
