import AblageCore
import SwiftUI

/// Keys in the search field that the search decides about (routed by `PanelKeyRouter` as `.searchKey`).
public enum SearchKey: Equatable, Sendable {
    /// ↓: next suggestion or filter entry, otherwise to the results.
    case down
    /// ↑: previous suggestion or filter entry, otherwise caret movement in the field.
    case up
    /// ⌫ in the empty field removes the last token, right after a word became a token it turns the token back
    /// into the word, otherwise normal text deletion.
    case deleteBackward
    /// ⌥Tab or ⇧Tab: previous section of the filter browser, otherwise field ↔ results like Tab (no suggestion taken).
    case backTab
}

extension ItemKind {
    /// SF Symbol for type filters.
    var searchSymbol: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        case .color: "paintpalette"
        }
    }
}

/// The icon of a token, suggestion or filter entry: type symbol, calendar, app icon or pinboard colour.
struct TokenIcon: View {
    var token: SearchToken
    var context: AppContext
    var size: CGFloat
    var tint: Color? = nil

    var body: some View {
        switch token {
        case .kind(let kind):
            symbol(kind.searchSymbol)
        case .date:
            symbol("calendar")
        case .app(let bundleID, _):
            if let icon = context.images.appIcon(bundleID) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size + 2, height: size + 2)
            } else {
                symbol("app")
            }
        case .pinboard(let id, _):
            Circle()
                .fill(context.store.pinboard(id)?.color.color ?? Color.secondary)
                .frame(width: size * 0.62, height: size * 0.62)
                .frame(width: size, height: size)
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: size * 0.78, weight: .medium))
            .foregroundStyle(tint ?? Color.secondary)
            .frame(width: size, height: size)
    }
}

/// A removable token in the search field.
struct TokenChip: View {
    var token: SearchToken
    var controller: SearchController
    var compact: Bool

    var body: some View {
        HStack(spacing: 4) {
            TokenIcon(token: token, context: controller.context, size: compact ? 11 : 13, tint: .primary.opacity(0.7))
            Text(token.label)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: Self.maximumLabelWidth)
            Button {
                controller.remove(token)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: compact ? 7 : 8, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12, height: 12)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Filter entfernen")
        }
        .font(.system(size: compact ? 11 : 12, weight: .medium))
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .frame(height: compact ? 19 : 22)
        .background(Color.accentColor.opacity(0.18), in: .capsule)
        .fixedSize()
        .help("\(token.category.title): \(token.label)")
    }

    static let maximumLabelWidth: CGFloat = 110

    /// Rough width for the field size (no text measuring in the toolbar layout).
    static func estimatedWidth(_ token: SearchToken, compact: Bool) -> CGFloat {
        let label = min(CGFloat(token.label.count) * (compact ? 6.2 : 6.8), maximumLabelWidth)
        return label + (compact ? 40 : 44)
    }
}
