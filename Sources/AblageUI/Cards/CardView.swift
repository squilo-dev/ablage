import AblageCore
import SwiftUI

/// One card (SPEC §5 anatomy): header band in the app colour, body by kind, footer line.
struct CardView: View {
    var item: ClipItem
    var model: PanelModel
    var size: CGSize
    var metrics: PanelMetrics
    var isSelected: Bool
    var highlight: [String]

    var body: some View {
        let headerHeight = metrics.headerHeight(cardHeight: size.height)
        let radius = metrics.cornerRadius
        let isRenaming = model.edit.renamingItemID == item.id
        VStack(spacing: 0) {
            CardHeader(item: item, model: model, metrics: metrics, height: headerHeight, isRenaming: isRenaming)
            CardBody(item: item, model: model, metrics: metrics, highlight: highlight)
                .padding(.trailing, reservesDotSpace ? 8 : 0)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .clipped()
            if !metrics.isCompact {
                CardFooter(item: item, model: model, height: metrics.footerHeight, highlight: highlight)
            }
        }
        .frame(width: size.width, height: size.height)
        .background(CardColors.background)
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
        }
        .overlay(alignment: .bottomTrailing) {
            if metrics.isCompact { PinboardDot(item: item, store: model.context.store).padding(6) }
        }
        .shadow(color: .black.opacity(0.16), radius: 3, y: 1.5)
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: radius + 3.5, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(-metrics.selectionOutset)
            }
        }
        .overlay {
            if !isRenaming {
                CardInteraction(
                    itemID: item.id,
                    model: model,
                    titleFrame: CGRect(x: 8, y: 2, width: size.width - 60, height: headerHeight * 0.6)
                )
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.displayTitle), \(GermanFormat.footer(for: item))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Compact cards show the pinboard dot at the bottom right, on top of the body: text and link lines keep clear of it.
    private var reservesDotSpace: Bool {
        metrics.isCompact && item.pinboardID != nil && (item.kind == .text || item.kind == .link)
    }
}

enum CardColors {
    static let background = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.16, alpha: 1)
            : NSColor(white: 1, alpha: 1)
    })
    static let mutedBackground = Color.primary.opacity(0.045)
}

/// Header band: title (or type name), relative time, app icon.
struct CardHeader: View {
    var item: ClipItem
    var model: PanelModel
    var metrics: PanelMetrics
    var height: CGFloat
    var isRenaming: Bool

    var body: some View {
        _ = model.appsVersion
        let bundleID = item.sourceApp?.bundleID
        let colors = HeaderColors.forApp(hex: bundleID.flatMap { model.context.store.app($0)?.headerColorHex })
        let icon = model.context.images.appIcon(bundleID)
        let compact = metrics.isCompact
        return HStack(alignment: .center, spacing: 6) {
            if compact {
                compactTitleLine(colors: colors)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    title(colors: colors, compact: compact)
                    Text(GermanFormat.relativeTime(item.lastCopiedAt, now: model.now))
                        .font(.system(size: 11))
                        .foregroundStyle(colors.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
            }
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: compact ? 17 : min(height - 12, 36), height: compact ? 17 : min(height - 12, 36))
                    .shadow(color: .black.opacity(0.15), radius: 1, y: 0.5)
            }
        }
        .padding(.leading, compact ? 9 : 12)
        .padding(.trailing, compact ? 7 : 9)
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(colors.background)
        .foregroundStyle(colors.foreground)
    }

    /// Narrowest a cut user title gets before the time is left out.
    static let minimumCompactTitleWidth: CGFloat = 56

    /// Compact header: title and short time on one line, the title has priority. The time shows when the whole
    /// title fits next to it; a long user title is cut down to `minimumCompactTitleWidth` to keep the time;
    /// on narrower cards the time is left out.
    @ViewBuilder
    private func compactTitleLine(colors: HeaderColors) -> some View {
        if isRenaming {
            title(colors: colors, compact: true)
        } else {
            let name = title(colors: colors, compact: true)
            let time = Text(GermanFormat.shortRelativeTime(item.lastCopiedAt, now: model.now))
                .font(.system(size: 10))
                .foregroundStyle(colors.secondary)
                .lineLimit(1)
                .fixedSize()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    name
                    Spacer(minLength: 4)
                    time
                }
                HStack(spacing: 4) {
                    name.frame(minWidth: 0, idealWidth: Self.minimumCompactTitleWidth, maxWidth: .infinity, alignment: .leading)
                    time
                }
                name.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func title(colors: HeaderColors, compact: Bool) -> some View {
        let font = Font.system(size: compact ? 12 : 13, weight: .semibold)
        if isRenaming {
            RenameField(item: item, controller: model.edit, size: compact ? 12 : 13, color: colors.foreground)
        } else {
            Text(item.displayTitle)
                .font(font)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }
}

/// Footer: "1.234 Zeichen", host, "1920 × 1080", file name or "3 Dateien"; pinboard dot at the right.
struct CardFooter: View {
    var item: ClipItem
    var model: PanelModel
    var height: CGFloat
    var highlight: [String] = []

    var body: some View {
        Text(Highlighter.footer(for: item, terms: highlight))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay(alignment: .trailing) {
                if let boardID = item.pinboardID, let board = model.context.store.pinboard(boardID) {
                    Circle()
                        .fill(board.color.color)
                        .frame(width: 8, height: 8)
                        .padding(.trailing, 10)
                        .help(board.name)
                }
            }
    }
}
