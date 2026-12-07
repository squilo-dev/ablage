import AblageCore
import SwiftUI

/// The filter button in the panel toolbar (right slot). Opens the filter browser (also ⌘F while searching).
struct FilterButton: View {
    var controller: SearchController
    var compact: Bool

    var body: some View {
        let active = !controller.tokens.isEmpty || controller.isFilterBrowserOpen
        Button {
            controller.toggleFilterBrowser()
        } label: {
            Image(systemName: active
                  ? "line.3.horizontal.decrease.circle.fill"
                  : "line.3.horizontal.decrease.circle")
                .font(.system(size: compact ? 15 : 17))
                .frame(width: compact ? 26 : 30, height: compact ? 26 : 30)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? Color.accentColor : Color.secondary)
        .help("Filter")
    }
}
