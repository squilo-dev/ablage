import AblageCore
import SwiftUI

/// The card body by kind (SPEC §5).
struct CardBody: View {
    var item: ClipItem
    var model: PanelModel
    var metrics: PanelMetrics
    var highlight: [String]

    var body: some View {
        switch item.kind {
        case .text:
            if item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !item.isRichText {
                UnavailableBody()
            } else {
                TextBody(item: item, model: model, fontSize: metrics.bodyFontSize, highlight: highlight)
            }
        case .link:
            LinkBody(item: item, model: model, metrics: metrics, highlight: highlight)
        case .image:
            ImageBody(item: item, model: model)
                .overlay(alignment: .bottom) { OCRMatchSnippet(item: item, terms: highlight, compact: metrics.isCompact) }
        case .file:
            FileBody(item: item, model: model, compact: metrics.isCompact)
                .overlay(alignment: .bottom) { FileNameMatchSnippet(item: item, terms: highlight, compact: metrics.isCompact) }
        case .color:
            ColorBody(item: item, compact: metrics.isCompact)
        }
    }
}

struct UnavailableBody: View {
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "eye.slash").font(.title3)
            Text("Vorschau nicht verfügbar").font(.caption)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Plain or rich text, first lines, search matches highlighted.
struct TextBody: View {
    var item: ClipItem
    var model: PanelModel
    var fontSize: CGFloat
    var highlight: [String]
    @ViewState private var rich: AttributedString?

    init(item: ClipItem, model: PanelModel, fontSize: CGFloat, highlight: [String]) {
        self.item = item
        self.model = model
        self.fontSize = fontSize
        self.highlight = highlight
        _rich = ViewState(initialValue: item.isRichText ? model.context.images.cachedRichText(for: item) : nil)
    }

    var body: some View {
        let base = rich ?? AttributedString(Highlighter.preview(item.text, terms: highlight))
        Text(Highlighter.highlight(base, terms: highlight))
            .font(.system(size: fontSize))
            .foregroundStyle(.primary)
            .lineSpacing(1.5)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 11)
            .padding(.top, 9)
            .task(id: item.updatedAt) {
                guard item.isRichText else { rich = nil; return }
                if let loaded = await model.context.images.richText(for: item, baseSize: fontSize) { rich = loaded }
            }
    }

    /// The first part of the text without leading blank lines.
    static func preview(_ text: String) -> String {
        let trimmed = text.drop { $0.isNewline || $0 == " " || $0 == "\t" }
        return String(trimmed.prefix(900))
    }
}

/// Link: preview image and title when fetched, else favicon + title, else the URL.
struct LinkBody: View {
    var item: ClipItem
    var model: PanelModel
    var metrics: PanelMetrics
    var highlight: [String]

    var body: some View {
        let title = item.linkTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlText = item.url?.absoluteString ?? item.text
        VStack(alignment: .leading, spacing: 6) {
            if let imageRef = item.linkImageRef, !metrics.isCompact {
                // Color.clear takes the proposed size; the filled image must not widen the card.
                Color.clear
                    .overlay { BlobImage(key: .blob(imageRef), model: model, contentMode: .fill) }
                    .clipped()
                HStack(alignment: .top, spacing: 6) {
                    favicon(size: 14)
                    Text(Highlighter.highlight(title ?? urlText, terms: highlight))
                        .font(.system(size: metrics.bodyFontSize, weight: .semibold))
                        .lineLimit(2)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .top, spacing: 8) {
                    if item.linkIconRef != nil {
                        favicon(size: metrics.isCompact ? 16 : 22)
                    } else {
                        Image(systemName: "link")
                            .font(.system(size: metrics.isCompact ? 13 : 16, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: metrics.isCompact ? 16 : 22, height: metrics.isCompact ? 16 : 22)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        if let title, !title.isEmpty {
                            Text(Highlighter.highlight(title, terms: highlight))
                                .font(.system(size: metrics.bodyFontSize + 1, weight: .semibold))
                                .lineLimit(3)
                        }
                        Text(Highlighter.highlight(urlText, terms: highlight))
                            .font(.system(size: metrics.bodyFontSize))
                            .foregroundStyle(title == nil ? Color.accentColor : Color.secondary)
                            .lineLimit(title == nil ? 5 : 3)
                            .truncationMode(.middle)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.top, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    @ViewBuilder
    private func favicon(size: CGFloat) -> some View {
        if let iconRef = item.linkIconRef {
            BlobImage(key: .blob(iconRef), model: model, contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: size * 0.2))
        }
    }
}

/// Image thumbnail, fitted on a muted background.
struct ImageBody: View {
    var item: ClipItem
    var model: PanelModel

    var body: some View {
        ZStack {
            CardColors.mutedBackground
            if let ref = item.thumbnailRef {
                BlobImage(key: .blob(ref), model: model, contentMode: .fit)
                    .padding(6)
            } else {
                Image(systemName: "photo").font(.largeTitle).foregroundStyle(.tertiary)
            }
        }
    }
}

/// File icon or QuickLook thumbnail; several files as a fanned stack.
struct FileBody: View {
    var item: ClipItem
    var model: PanelModel
    var compact: Bool

    var body: some View {
        let urls = item.fileURLs
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height) * (urls.count > 1 ? 0.62 : 0.78)
            ZStack {
                if urls.count == 1, let url = urls.first {
                    FileThumbnail(url: url, model: model, side: side)
                } else {
                    ForEach(Array(urls.prefix(3).enumerated().reversed()), id: \.offset) { index, url in
                        Image(nsImage: model.context.images.fileIcon(url))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: side, height: side)
                            .rotationEffect(.degrees(Double(index) * 9 - 9))
                            .offset(x: CGFloat(index) * side * 0.22 - side * 0.22, y: 0)
                            .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .padding(compact ? 4 : 10)
    }
}

/// QuickLook thumbnail of a file, falling back to the Finder icon.
struct FileThumbnail: View {
    var url: URL
    var model: PanelModel
    var side: CGFloat
    @ViewState private var thumbnail: NSImage?

    var body: some View {
        let key = CardImageCache.Key.quickLook(path: url.path, side: 256)
        Group {
            if let image = thumbnail ?? model.context.images.cached(key) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: side * 1.15, maxHeight: side)
                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
            } else {
                Image(nsImage: model.context.images.fileIcon(url))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: side, height: side)
            }
        }
        .task(id: url) {
            thumbnail = await model.context.images.image(key)
        }
    }
}

/// Colour swatch filling the body, hex in a contrasting colour.
struct ColorBody: View {
    var item: ClipItem
    var compact: Bool

    var body: some View {
        let rgb = item.colorHex.flatMap(RGB.init(hex:)) ?? RGB(red: 0.5, green: 0.5, blue: 0.5)
        ZStack {
            rgb.color
            Text(rgb.hex)
                .font(.system(size: compact ? 14 : 19, weight: .semibold, design: .monospaced))
                .foregroundStyle(rgb.prefersDarkText ? Color.black.opacity(0.8) : Color.white)
        }
    }
}

/// An image from the blob store, loaded off the main actor.
struct BlobImage: View {
    var key: CardImageCache.Key
    var model: PanelModel
    var contentMode: ContentMode
    @ViewState private var image: NSImage?

    var body: some View {
        Group {
            if let image = image ?? model.context.images.cached(key) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: contentMode)
            } else {
                Color.clear
            }
        }
        .task(id: key) {
            image = await model.context.images.image(key)
        }
    }
}
