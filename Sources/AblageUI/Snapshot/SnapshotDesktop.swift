import SwiftUI

/// A fake desktop with the panel at the bottom. Offscreen rendering cannot sample what is behind a window,
/// so the Liquid Glass background is approximated with a translucent fill (live: `NSGlassEffectView`).
struct SnapshotDesktop<Content: View>: View {
    var panelHeight: CGFloat
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let radius = PanelMetrics(height: panelHeight).panelCornerRadius
        ZStack(alignment: .bottom) {
            wallpaper
            content()
                .frame(height: panelHeight)
                .frame(maxWidth: .infinity)
                .background(FakeGlass(cornerRadius: radius))
                .clipShape(.rect(cornerRadius: radius, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 16, y: 4)
                .padding(PanelMetrics.screenMargin)
        }
    }

    private var wallpaper: some View {
        let dark = colorScheme == .dark
        return LinearGradient(
            colors: dark
                ? [Color(red: 0.10, green: 0.12, blue: 0.22), Color(red: 0.20, green: 0.10, blue: 0.26), Color(red: 0.05, green: 0.18, blue: 0.22)]
                : [Color(red: 0.55, green: 0.72, blue: 0.95), Color(red: 0.86, green: 0.70, blue: 0.86), Color(red: 0.98, green: 0.82, blue: 0.62)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
        .overlay {
            ZStack {
                Circle()
                    .fill((dark ? Color.purple : Color.orange).opacity(0.35))
                    .frame(width: 520, height: 520)
                    .blur(radius: 90)
                    .offset(x: -380, y: 60)
                Circle()
                    .fill((dark ? Color.teal : Color.blue).opacity(0.3))
                    .frame(width: 600, height: 600)
                    .blur(radius: 110)
                    .offset(x: 420, y: 120)
            }
        }
        .clipped()
    }
}

/// Stand-in for Liquid Glass in snapshots.
struct FakeGlass: View {
    var cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(dark ? Color(white: 0.14).opacity(0.78) : Color(white: 0.97).opacity(0.72))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(dark ? 0.16 : 0.6), lineWidth: 1)
            )
    }
}
