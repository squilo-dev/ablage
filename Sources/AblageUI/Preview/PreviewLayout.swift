import AblageCore
import CoreGraphics

/// Size and position of the preview window: centred above the panel, sized by content, clamped to the screen.
enum PreviewLayout {
    /// Distance to the screen edges.
    static let margin: CGFloat = 8
    /// Distance between preview and panel.
    static let gap: CGFloat = 12
    static let minimumSize = CGSize(width: 380, height: 220)
    /// Header bar of the preview (title, actions).
    static let headerHeight: CGFloat = 58
    static let cornerRadius: CGFloat = 24

    /// Preferred window size for an item. `scale`: backing scale of the screen (pixels per point).
    static func idealSize(for item: ClipItem, scale: CGFloat) -> CGSize {
        switch PreviewKind.of(item) {
        case .text(let rich): return textSize(item.text, rich: rich)
        case .link: return CGSize(width: 1080, height: 780)
        case .file: return CGSize(width: 860, height: 700)
        case .files:
            let rows = CGFloat(min(item.fileURLs.count, 9))
            return CGSize(width: 640, height: headerHeight + 24 + rows * 52)
        case .color: return CGSize(width: 560, height: 500)
        case .unavailable: return CGSize(width: 520, height: 320)
        case .image:
            guard let size = item.imageSize, size.width > 0, size.height > 0 else {
                return CGSize(width: 820, height: 620)
            }
            // Actual size on screen, fitted into 1100 × 760 points of image area.
            let points = CGSize(width: CGFloat(size.width) / max(scale, 1), height: CGFloat(size.height) / max(scale, 1))
            let fit = min(1, 1100 / points.width, 760 / points.height)
            let padding: CGFloat = 24
            return CGSize(
                width: max(points.width * fit + 2 * padding, minimumSize.width).rounded(),
                height: max(points.height * fit + 2 * padding + headerHeight, minimumSize.height).rounded()
            )
        }
    }

    /// Text: as large as the text needs, between 520 × 220 and 820 × 620 points. Estimated from the character
    /// count per line (14 pt system font, about 7 pt per character); rich text gets some extra height.
    static func textSize(_ text: String, rich: Bool) -> CGSize {
        let maxWidth: CGFloat = 820, maxHeight: CGFloat = 620
        let chrome: CGFloat = 2 * 12 + 2 * 20     // surface margin + text inset
        let charsPerLine = Int((maxWidth - chrome) / 7.2)
        var lines = 0
        var longest = 0
        for line in text.prefix(8000).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            longest = max(longest, line.count)
            lines += max(1, (line.count + charsPerLine - 1) / charsPerLine)
            if lines > 40 { break }
        }
        let lineHeight: CGFloat = rich ? 23 : 20
        let width = min(max(CGFloat(longest) * 7.2 + chrome + 8, 520), maxWidth)
        let height = min(headerHeight + 12 + 2 * 18 + CGFloat(lines) * lineHeight + 12, maxHeight)
        return CGSize(width: width.rounded(), height: max(height, minimumSize.height).rounded())
    }

    /// Window frame (bottom-left origin, screen coordinates). `visible`: the screen's visible frame;
    /// `panel`: the panel's frame, if it is on screen.
    static func frame(ideal: CGSize, visible: CGRect, panel: CGRect?) -> CGRect {
        let top = visible.maxY - margin
        let bottom = (panel.map { $0.maxY + gap }) ?? (visible.minY + margin)
        let width = min(max(ideal.width, minimumSize.width), visible.width - 2 * margin).rounded()
        var height = min(max(ideal.height, minimumSize.height), top - bottom).rounded()
        var y = bottom
        if height < minimumSize.height {
            // Not enough room above the panel (very tall panel): overlap it from the top of the screen.
            height = min(max(ideal.height, minimumSize.height), visible.height - 2 * margin).rounded()
            y = top - height
        } else {
            // Centred in the free space above the panel, but never far from it.
            y = bottom + min(((top - bottom) - height) / 2, 60).rounded()
        }
        let x = (visible.midX - width / 2).rounded()
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
