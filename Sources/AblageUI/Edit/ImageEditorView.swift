import AblageCore
import SwiftUI

/// "Bild bearbeiten": Links drehen, Rechts drehen, Hintergrund entfernen / wiederherstellen, Text erkennen.
struct ImageEditorView: View {
    var document: ImageDocument
    var session: EditorSession

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            canvas
        }
    }

    private var toolbar: some View {
        let disabled = document.state != .ready || document.isBusy || session.isSaving
        return HStack(spacing: 8) {
            Button {
                session.notice = nil
                Task { await document.rotate(clockwise: false) }
            } label: {
                Image(systemName: "rotate.left")
                    .frame(width: 22)
            }
            .help("Links drehen")
            .accessibilityLabel("Links drehen")
            Button {
                session.notice = nil
                Task { await document.rotate(clockwise: true) }
            } label: {
                Image(systemName: "rotate.right")
                    .frame(width: 22)
            }
            .help("Rechts drehen")
            .accessibilityLabel("Rechts drehen")
            Divider().frame(height: 18).padding(.horizontal, 2)
            if document.backgroundRemoved {
                Button {
                    session.notice = nil
                    document.restoreBackground()
                } label: {
                    Label("Hintergrund wiederherstellen", systemImage: "photo")
                }
            } else {
                Button {
                    session.notice = nil
                    Task { await document.removeBackground() }
                } label: {
                    Label("Hintergrund entfernen", systemImage: "person.and.background.dotted")
                }
            }
            Spacer(minLength: 8)
            Button {
                session.recognizeTextAsNewItem()
            } label: {
                Label("Text erkennen", systemImage: "text.viewfinder")
            }
            .help("Erkannten Text als neuen Texteintrag sichern")
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(.bordered)
        .disabled(disabled)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    @ViewBuilder
    private var canvas: some View {
        ZStack {
            Color(nsColor: .underPageBackgroundColor)
            switch document.state {
            case .loading:
                ProgressView().controlSize(.small)
            case .failed:
                Text("Bild kann nicht geladen werden.")
                    .foregroundStyle(.secondary)
            case .ready:
                if let image = document.image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .background {
                            if document.backgroundRemoved { Checkerboard() }
                        }
                        .shadow(color: .black.opacity(document.backgroundRemoved ? 0 : 0.18), radius: 4, y: 1)
                        .padding(20)
                        .opacity(document.activity == .removingBackground ? 0.5 : 1)
                }
            }
            if let activity = document.activity, activity != .rotating {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(activity.message)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
            }
        }
    }
}

/// Size of the image, or the result of the last action.
struct ImageStatusLine: View {
    var document: ImageDocument
    var notice: String?

    var body: some View {
        if let message = document.message {
            Text(message).foregroundStyle(.secondary)
        } else if let notice {
            Label(notice, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.secondary)
        } else if let size = document.pixelSize {
            Text("\(GermanFormat.number(size.width)) × \(GermanFormat.number(size.height))")
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }
}

/// Grey checkerboard behind transparent images.
struct Checkerboard: View {
    var square: CGFloat = 10

    var body: some View {
        Canvas { context, size in
            let columns = Int((size.width / square).rounded(.up))
            let rows = Int((size.height / square).rounded(.up))
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.92)))
            for row in 0..<rows {
                for column in 0..<columns where (row + column) % 2 == 1 {
                    let rect = CGRect(x: CGFloat(column) * square, y: CGFloat(row) * square, width: square, height: square)
                    context.fill(Path(rect), with: .color(Color(white: 0.78)))
                }
            }
        }
    }
}
