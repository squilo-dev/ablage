import AblageCore
import SwiftUI

/// The panel content (SPEC §5): toolbar, optional access hint, card strip, prompts.
/// The glass background comes from the window (`NSGlassEffectView`); this view is transparent.
public struct PanelView: View {
    var model: PanelModel

    public init(model: PanelModel) {
        self.model = model
    }

    public var body: some View {
        GeometryReader { geometry in
            let metrics = PanelMetrics(height: geometry.size.height)
            VStack(spacing: 0) {
                PanelToolbar(model: model, metrics: metrics)
                if model.context.accessState.needsUserAction {
                    AccessHintBanner(model: model, compact: metrics.isCompact)
                        .padding(.horizontal, metrics.sidePadding)
                        .padding(.bottom, 4)
                }
                CardStripView(model: model, metrics: metrics)
            }
            .overlay { SearchOverlays(model: model, metrics: metrics) }
            .overlay(alignment: .top) {
                ResizeHandle(model: model)
                    .frame(height: 6)
            }
            .overlay {
                if let prompt = model.prompt {
                    PanelPromptView(prompt: prompt, model: model)
                }
            }
            .overlay { PinboardOverlay(controller: model.pinboards) }
        }
    }
}

/// Toolbar: search field (left), list tabs and "+" (centre), pause indicator and filter button (right).
struct PanelToolbar: View {
    var model: PanelModel
    var metrics: PanelMetrics

    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                SearchFieldView(controller: model.search, compact: metrics.isCompact)
                Spacer(minLength: 0)
                PauseIndicator(pause: model.context.pause, compact: metrics.isCompact)
                FilterButton(controller: model.search, compact: metrics.isCompact)
            }
            HStack(spacing: 4) {
                PinboardTabsView(
                    controller: model.pinboards, panel: model, compact: metrics.isCompact,
                    searchFieldWidth: SearchFieldView.width(for: model.search, compact: metrics.isCompact)
                )
                Button {
                    model.pinboards.beginNewPinboard(pinning: [])
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: metrics.isCompact ? 12 : 13, weight: .semibold))
                        .frame(width: metrics.isCompact ? 26 : 30, height: metrics.isCompact ? 26 : 30)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Neues Pinboard (⇧⌘N)")
            }
        }
        .padding(.horizontal, metrics.sidePadding)
        .padding(.top, 4)
        .frame(height: metrics.toolbarHeight)
    }
}

/// "Pausiert bis 14:30" in the toolbar while capturing is paused. Click resumes.
struct PauseIndicator: View {
    var pause: PauseController
    var compact: Bool

    var body: some View {
        if pause.isPaused, let text = pause.statusText() {
            Button {
                pause.resume()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "pause.circle.fill")
                    Text(text)
                }
                .font((compact ? Font.caption : Font.callout).weight(.medium))
                .foregroundStyle(Color.orange)
                .padding(.horizontal, 10)
                .frame(height: compact ? 24 : 28)
                .background(Color.orange.opacity(0.15), in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .help("Fortsetzen (⌘T)")
        }
    }
}
