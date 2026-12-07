import AblageCore
import SwiftUI

/// Filter suggestions below the search field. ↑/↓ choose, ↩ takes the chosen one, Tab the first, Esc hides.
struct SuggestionPopup: View {
    var controller: SearchController
    var width: CGFloat
    var compact: Bool

    static func rowHeight(compact: Bool) -> CGFloat { compact ? 24 : 28 }
    static let padding: CGFloat = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(controller.suggestions.enumerated()), id: \.element.token.key) { index, suggestion in
                SuggestionRow(
                    suggestion: suggestion,
                    context: controller.context,
                    isChosen: controller.suggestionIndex == index,
                    keyHint: keyHint(at: index),
                    height: Self.rowHeight(compact: compact)
                )
                .contentShape(.rect)
                .onTapGesture { controller.accept(suggestion) }
            }
        }
        .padding(Self.padding)
        .frame(width: width)
        .background(SearchColors.popup, in: .rect(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .accessibilityLabel("Filtervorschläge")
    }

    private func keyHint(at index: Int) -> String? {
        if let chosen = controller.suggestionIndex { return chosen == index ? "↩" : nil }
        return index == 0 ? "⇥" : nil
    }
}

struct SuggestionRow: View {
    var suggestion: SearchSuggestion
    var context: AppContext
    var isChosen: Bool
    var keyHint: String?
    var height: CGFloat

    var body: some View {
        HStack(spacing: 8) {
            TokenIcon(token: suggestion.token, context: context, size: 15, tint: isChosen ? .white : nil)
            Text(label)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Text(suggestion.token.category.title)
                .font(.system(size: 11))
                .foregroundStyle(isChosen ? Color.white.opacity(0.85) : Color.secondary)
            if let keyHint {
                Text(keyHint)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isChosen ? Color.white : Color.secondary)
                    .frame(minWidth: 18, minHeight: 16)
                    .overlay {
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(isChosen ? Color.white.opacity(0.7) : Color.secondary.opacity(0.5), lineWidth: 0.75)
                    }
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(isChosen ? Color.white : Color.primary)
        .padding(.horizontal, 8)
        .frame(height: height)
        .background(isChosen ? Color.accentColor : Color.clear, in: .rect(cornerRadius: 7, style: .continuous))
    }

    /// The label with the typed part in bold.
    private var label: AttributedString {
        var label = AttributedString(suggestion.token.label)
        let plain = String(label.characters)
        for range in SearchText.matchRanges(of: [suggestion.fragment], in: plain) {
            if let converted = Range(range, in: label) { label[converted].font = .system(size: 13, weight: .bold) }
        }
        return label
    }
}

/// Colours of the search popups.
enum SearchColors {
    static let popup = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.19, alpha: 1)
            : NSColor(white: 0.995, alpha: 1)
    })
}
