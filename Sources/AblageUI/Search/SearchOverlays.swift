import AblageCore
import SwiftUI

/// Search popups drawn inside the panel (keeps it non-activating and renders in snapshots): the suggestion list
/// below the field and the filter browser below the filter button. `PanelView` places this over its content.
struct SearchOverlays: View {
    var model: PanelModel
    var metrics: PanelMetrics

    var body: some View {
        let search = model.search
        let compact = metrics.isCompact
        let available = metrics.height - metrics.toolbarHeight - 8
        let rowHeight = SuggestionPopup.rowHeight(compact: compact)
        let fitting = max(Int((available - SuggestionPopup.padding * 2) / (rowHeight + 1)), 1)
        ZStack(alignment: .topLeading) {
            if search.isFilterBrowserOpen {
                // A click next to the browser closes it, like a popover.
                Color.black.opacity(0.001)
                    .contentShape(.rect)
                    .onTapGesture { search.isFilterBrowserOpen = false }
                    .padding(.top, metrics.toolbarHeight)
                FilterBrowser(controller: search, height: max(available, 90), compact: compact)
                    .frame(maxWidth: .infinity, alignment: .topTrailing)
                    .padding(.top, metrics.toolbarHeight + 2)
                    .padding(.trailing, metrics.sidePadding)
            } else if search.showsSuggestions {
                SuggestionPopup(
                    controller: search,
                    width: max(SearchFieldView.width(for: search, compact: compact), 260),
                    compact: compact
                )
                .padding(.top, metrics.toolbarHeight - 2)
                .padding(.leading, metrics.sidePadding)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(search.isFilterBrowserOpen || search.showsSuggestions)
        .onChange(of: fitting, initial: true) { _, value in
            let limit = min(value, SearchSuggester.defaultLimit)
            if search.suggestionLimit != limit { search.suggestionLimit = limit }
        }
    }
}

/// Recognised text of an image card around the first match, with the match highlighted (search inside images).
struct OCRMatchSnippet: View {
    var item: ClipItem
    var terms: [String]
    var compact: Bool

    var body: some View {
        if !terms.isEmpty, let ocr = item.ocrText, !ocr.isEmpty, let excerpt = SearchText.excerpt(of: ocr, terms: terms) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "text.viewfinder")
                    .foregroundStyle(.secondary)
                Text(Highlighter.highlight(excerpt, terms: terms))
                    .lineLimit(compact ? 1 : 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: compact ? 10 : 11))
            .padding(.leading, 8)
            .padding(.trailing, MatchSnippet.trailingPadding(for: item, compact: compact))
            .padding(.vertical, compact ? 3 : 5)
            .background(CardColors.background.opacity(0.94))
            .help("Text im Bild")
        }
    }
}

/// Matching file names on a file card with several files or in the compact layout (single files in the normal
/// layout show the match in the footer).
struct FileNameMatchSnippet: View {
    var item: ClipItem
    var terms: [String]
    var compact: Bool

    var body: some View {
        let names = Highlighter.matchingFileNames(of: item, terms: terms, compact: compact)
        if !names.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "doc")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(names.prefix(compact ? 1 : 2).enumerated()), id: \.offset) { _, name in
                        Text(Highlighter.mark(name, terms: terms))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: compact ? 10 : 11))
            .padding(.leading, 8)
            .padding(.trailing, MatchSnippet.trailingPadding(for: item, compact: compact))
            .padding(.vertical, compact ? 3 : 5)
            .background(CardColors.background.opacity(0.94))
            .help("Dateiname")
        }
    }
}

enum MatchSnippet {
    /// Compact cards draw the pinboard dot in the bottom right corner (`CardView`); the snippet keeps clear of it.
    static func trailingPadding(for item: ClipItem, compact: Bool) -> CGFloat {
        compact && item.isPinned ? 22 : 8
    }
}
