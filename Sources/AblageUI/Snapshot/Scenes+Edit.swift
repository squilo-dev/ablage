import AblageCore
import AppKit
import SwiftUI

/// Snapshot scenes of the editor. Add scenes here; names should start with "edit-".
extension SnapshotRegistry {
    static let editScenes: [SnapshotScene] = [
        editorScene("edit-text", kind: .text) { env, controller, fixture in
            let session = try session(controller, fixture, "protocol")
            if case .text(let document) = session.content {
                let text = document.content.string as NSString
                document.selectionOnAttach = text.range(of: "Montag")
            }
            return session
        },
        editorScene("edit-text-plain", kind: .text) { env, controller, fixture in
            try session(controller, fixture, "long-mail")
        },
        editorScene("edit-text-new", kind: .newText) { env, controller, fixture in
            controller.makeNewTextSession(in: .pinboard(try fixture.pinboard("Arbeit")))
        },
        editorScene("edit-unsaved", kind: .text) { env, controller, fixture in
            let session = try session(controller, fixture, "meeting")
            if case .text(let document) = session.content {
                document.setContent(NSAttributedString(
                    string: "Treffen wir uns um 16 Uhr am Seiteneingang?",
                    attributes: [.font: TextFormatting.baseFont]
                ))
            }
            session.requestClose()
            return session
        },
        editorScene("edit-link", kind: .link) { env, controller, fixture in
            try session(controller, fixture, "news-link")
        },
        editorScene("edit-link-invalid", kind: .link) { env, controller, fixture in
            let session = try session(controller, fixture, "swiftui-link")
            if case .link(let document) = session.content {
                document.address = "developer apple com/swiftui"
            }
            return session
        },
        editorScene("edit-color", kind: .color) { env, controller, fixture in
            let session = try session(controller, fixture, "color-orange")
            if case .color(let document) = session.content {
                document.hexText = "#E2552B"
            }
            return session
        },
        editorScene("edit-image", kind: .image) { env, controller, fixture in
            let session = try session(controller, fixture, "photo")
            if case .image(let document) = session.content { await document.load() }
            return session
        },
        editorScene("edit-image-cutout", kind: .image) { env, controller, fixture in
            let session = try session(controller, fixture, "chart")
            if case .image(let document) = session.content {
                await document.load()
                if let image = document.image, let cutout = SnapshotDrawing.ellipseCutout(of: image) {
                    document.setBackgroundRemoved(cutout)
                }
                await document.rotate(clockwise: true)
            }
            return session
        },
        SnapshotScene(name: "edit-rename", owner: "edit", size: panelSize(300)) { env in
            let (context, fixture) = try await env.makeContext()
            let model = env.makePanel(context: context)
            let id = try fixture.item("protocol")
            model.select(id)
            if let item = context.store.item(id) { model.edit.beginRename(item) }
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        SnapshotScene(name: "edit-rename-untitled", owner: "edit", size: panelSize(300)) { env in
            let (context, fixture) = try await env.makeContext()
            let model = env.makePanel(context: context)
            let id = try fixture.item("news-link")
            model.select(id)
            if let item = context.store.item(id) { model.edit.beginRename(item) }
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
    ]

    /// An editor window of `kind` on a plain desktop, with a drawn title bar (window chrome does not render
    /// offscreen).
    private static func editorScene(
        _ name: String, kind: EditorKind,
        build: @escaping @MainActor @Sendable (SnapshotEnvironment, EditController, SnapshotFixture) async throws -> EditorSession
    ) -> SnapshotScene {
        let margin: CGFloat = 40
        let size = CGSize(width: kind.size.width + 2 * margin,
                          height: kind.size.height + EditorSnapshotFrame.titleBarHeight + 2 * margin)
        return SnapshotScene(name: name, owner: "edit", size: size) { env in
            let (context, fixture) = try await env.makeContext()
            let model = env.makePanel(context: context)
            let session = try await build(env, model.edit, fixture)
            return env.hosting(EditorSnapshotFrame(session: session, margin: margin), size: size)
        }
    }

    @MainActor
    private static func session(_ controller: EditController, _ fixture: SnapshotFixture, _ key: String) throws -> EditorSession {
        let id = try fixture.item(key)
        guard let item = controller.context.store.item(id), let session = controller.makeSession(for: item) else {
            throw SnapshotError.missingFixture(key)
        }
        return session
    }
}

/// The editor in a drawn window frame on a plain background.
struct EditorSnapshotFrame: View {
    nonisolated static let titleBarHeight: CGFloat = 28
    var session: EditorSession
    var margin: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        ZStack {
            LinearGradient(
                colors: dark
                    ? [Color(red: 0.10, green: 0.12, blue: 0.22), Color(red: 0.16, green: 0.10, blue: 0.22)]
                    : [Color(red: 0.62, green: 0.76, blue: 0.95), Color(red: 0.90, green: 0.78, blue: 0.86)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18),
                             Color(red: 0.16, green: 0.79, blue: 0.25)], id: \.self) { color in
                        Circle().fill(color).frame(width: 12, height: 12)
                    }
                    Text(session.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 14)
                    Spacer()
                }
                .padding(.leading, 12)
                .frame(height: Self.titleBarHeight)
                .frame(maxWidth: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
                EditorView(session: session)
                    .frame(width: session.kind.size.width, height: session.kind.size.height)
                    .environment(\.controlActiveState, .key)
            }
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(dark ? 0.25 : 0.12), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.3), radius: 22, y: 8)
            .padding(margin)
        }
    }
}

extension SnapshotDrawing {
    /// The image with everything outside a centred ellipse transparent (stands in for Vision in snapshots).
    static func ellipseCutout(of image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.addEllipse(in: rect.insetBy(dx: CGFloat(width) * 0.18, dy: CGFloat(height) * 0.12))
        context.clip()
        context.draw(image, in: rect)
        return context.makeImage()
    }
}
