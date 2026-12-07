import AblageCore
import SwiftUI

/// Content of the preview window: header (app icon, title, details, actions) and the item by kind.
/// The window background is Liquid Glass (live) or `FakeGlass` (snapshots).
struct PreviewView: View {
    var controller: PreviewController

    var body: some View {
        if let item = controller.current {
            VStack(spacing: 0) {
                PreviewHeader(item: item, controller: controller)
                PreviewBody(item: item, payload: controller.payload, controller: controller)
                    .id(item.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Vorschau: \(item.displayTitle)")
        } else {
            Color.clear
        }
    }
}

enum PreviewColors {
    /// Solid surface for text, pages and lists on the glass.
    static let surface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.13, alpha: 0.92)
            : NSColor(white: 1, alpha: 0.94)
    })
    static let separator = Color.primary.opacity(0.08)
}

/// App icon, title, "Mail · vor 5 Min. · 712 Zeichen", position, actions, close button.
struct PreviewHeader: View {
    var item: ClipItem
    var controller: PreviewController

    var body: some View {
        let context = controller.context
        let icon = context.images.appIcon(item.sourceApp?.bundleID)
        HStack(spacing: 10) {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 30, height: 30)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(PreviewHeader.subtitle(for: item, now: controller.clock))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            if controller.items.count > 1 {
                Text("\(controller.selectedIndex + 1) von \(controller.items.count)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            PreviewActions(item: item, controller: controller)
            PreviewIconButton(symbol: "xmark", label: "Schließen", help: "Schließen (Leertaste)") {
                controller.close()
            }
        }
        .padding(.horizontal, 16)
        .frame(height: PreviewLayout.headerHeight)
    }

    /// Source app, relative time and the card footer detail (not for colours: the body shows the values).
    static func subtitle(for item: ClipItem, now: Date) -> String {
        var parts: [String] = []
        if let app = item.sourceApp?.name, !app.isEmpty { parts.append(app) }
        parts.append(GermanFormat.relativeTime(item.lastCopiedAt, now: now))
        if item.kind != .color, PreviewKind.of(item) != .unavailable {
            let detail = GermanFormat.footer(for: item)
            if !detail.isEmpty { parts.append(detail) }
        }
        return parts.joined(separator: " · ")
    }
}

extension PreviewController {
    /// The panel's clock, so the preview shows the same relative time as the card and updates with it.
    var clock: Date { panel?.now ?? context.now() }
}

/// Buttons by kind: Öffnen, Im Finder zeigen, zoom.
struct PreviewActions: View {
    var item: ClipItem
    var controller: PreviewController

    var body: some View {
        HStack(spacing: 6) {
            switch PreviewKind.of(item) {
            case .image:
                let zoom = controller.zoom
                PreviewIconButton(symbol: "minus.magnifyingglass", label: "Verkleinern", help: "Verkleinern (⌘−)") {
                    zoom.perform(.zoomOut)
                }
                Button { zoom.perform(.fit) } label: {
                    Text(zoom.percentText)
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44)
                }
                .buttonStyle(.plain)
                .help("Einpassen (⌘0)")
                PreviewIconButton(symbol: "plus.magnifyingglass", label: "Vergrößern", help: "Vergrößern (⌘+)") {
                    zoom.perform(.zoomIn)
                }
                PreviewButton(title: "Öffnen", help: "In der Standard-App öffnen (⌘O)") { controller.open(item) }
            case .link:
                PreviewButton(title: "Öffnen", help: item.url?.scheme == "mailto" ? "In Mail öffnen (⌘O)" : "Im Browser öffnen (⌘O)") {
                    controller.open(item)
                }
            case .file, .files:
                PreviewButton(title: "Im Finder zeigen", help: "Im Finder zeigen") { controller.revealInFinder(item) }
                PreviewButton(title: "Öffnen", help: "Öffnen (⌘O)") { controller.open(item) }
            case .text, .color, .unavailable:
                EmptyView()
            }
        }
    }
}

/// The item by kind, on a solid surface where the content needs one.
struct PreviewBody: View {
    var item: ClipItem
    var payload: PreviewPayload?
    var controller: PreviewController

    var body: some View {
        switch payload {
        case nil:
            Color.clear
        case .text(let text)?:
            surface { TextPreview(text: text) }
        case .image(let image)?:
            surface(fill: Color.primary.opacity(0.04)) {
                ImagePreview(image: image, zoom: controller.zoom).padding(10)
            }
        case .link(let link)?:
            surface { LinkPreview(payload: link, live: controller.showsLivePages && LinkMetadataService.isFetchable(link.url)) }
        case .file(let file)?:
            surface { FilePreview(file: file, live: !controller.context.isSnapshot) }
        case .files(let files)?:
            surface { FileListPreview(files: files) { controller.open(fileAt: $0) } }
        case .color(let rgb)?:
            ColorPreview(color: rgb) { controller.copyToPasteboard($0, of: item) }
        case .unavailable?:
            UnavailablePreview()
        }
    }

    private func surface<Content: View>(fill: Color = PreviewColors.surface, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fill))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            }
            .padding([.horizontal, .bottom], 12)
    }
}

/// Text button in a capsule (renders the same live and in snapshots).
struct PreviewButton: View {
    var title: String
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Round icon button.
struct PreviewIconButton: View {
    var symbol: String
    var label: String
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(help)
    }
}
