import AblageCore
import SwiftUI

/// Filter browser (SPEC §6): sections Typ, App, Pinboard, Datum side by side. Several types, apps and pinboards
/// can be combined, one date. Opens with the filter button or ⌘F while searching; ↑/↓ choose, ↩ toggles,
/// Tab jumps to the next section, Esc closes.
struct FilterBrowser: View {
    var controller: SearchController
    var height: CGFloat
    var compact: Bool

    static let columnWidths: [SearchToken.Category: CGFloat] = [.kind: 128, .app: 196, .pinboard: 150, .date: 140]
    static let spacing: CGFloat = 14
    static let padding: CGFloat = 12
    static var width: CGFloat {
        SearchToken.Category.allCases.reduce(0) { $0 + (columnWidths[$1] ?? 140) }
            + spacing * CGFloat(SearchToken.Category.allCases.count - 1) + padding * 2
    }

    var body: some View {
        let sections = controller.filterSections()
        VStack(alignment: .leading, spacing: compact ? 4 : 8) {
            HStack {
                Text("Filter")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if !controller.tokens.isEmpty {
                    Button("Zurücksetzen") { controller.clearFilters() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.accentColor)
                }
            }
            HStack(alignment: .top, spacing: Self.spacing) {
                ForEach(sections) { section in
                    FilterColumn(controller: controller, category: section.category, tokens: section.tokens, compact: compact)
                        .frame(width: Self.columnWidths[section.category] ?? 140)
                }
            }
        }
        .padding(Self.padding)
        .frame(width: Self.width, height: height, alignment: .topLeading)
        .background(SearchColors.popup, in: .rect(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
    }
}

struct FilterColumn: View {
    var controller: SearchController
    var category: SearchToken.Category
    var tokens: [SearchToken]
    var compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(category.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
            if tokens.isEmpty {
                Text(emptyText)
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 6)
                    .padding(.top, 2)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(tokens, id: \.key) { token in
                                FilterRow(
                                    token: token,
                                    context: controller.context,
                                    isSelected: controller.isSelected(token),
                                    isChosen: controller.browserHighlight == token.key,
                                    height: compact ? 22 : 24
                                )
                                .id(token.key)
                                .contentShape(.rect)
                                .onTapGesture { controller.toggle(token) }
                            }
                        }
                    }
                    .scrollIndicators(.automatic)
                    .onChange(of: controller.browserHighlight) { _, key in
                        guard let key, tokens.contains(where: { $0.key == key }) else { return }
                        proxy.scrollTo(key)
                    }
                }
            }
        }
    }

    private var emptyText: String {
        switch category {
        case .app: "Keine Apps"
        case .pinboard: "Keine Pinboards"
        default: ""
        }
    }
}

struct FilterRow: View {
    var token: SearchToken
    var context: AppContext
    var isSelected: Bool
    var isChosen: Bool
    var height: CGFloat

    var body: some View {
        HStack(spacing: 7) {
            TokenIcon(token: token, context: context, size: 14)
            Text(token.label)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 6)
        .frame(height: height)
        .background(background, in: .rect(cornerRadius: 6, style: .continuous))
        .overlay {
            if isChosen {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var background: Color {
        isSelected ? Color.accentColor.opacity(0.16) : Color.clear
    }
}
