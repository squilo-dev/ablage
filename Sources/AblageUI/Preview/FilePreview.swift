import AppKit
import QuickLookUI
import SwiftUI

/// One file: Quick Look (`QLPreviewView`); in snapshots the Quick Look thumbnail. Missing files show a hint.
struct FilePreview: View {
    var file: FilePayload
    /// Use `QLPreviewView` (live app). Snapshots cannot render it.
    var live: Bool

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if !file.exists {
                    MissingFileView(file: file)
                } else if live {
                    QuickLookView(url: file.url)
                } else {
                    Image(nsImage: file.thumbnail ?? file.icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: file.thumbnail == nil ? 160 : .infinity,
                               maxHeight: file.thumbnail == nil ? 160 : .infinity)
                        .shadow(color: .black.opacity(0.15), radius: 4, y: 1)
                        .padding(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
            HStack(spacing: 8) {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(file.folder)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer(minLength: 8)
                if let size = file.size {
                    Text(PreviewFormat.bytes(size)).foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11.5))
            .padding(.horizontal, 16)
            .frame(height: 34)
        }
    }
}

struct MissingFileView: View {
    var file: FilePayload

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: file.icon)
                .resizable()
                .frame(width: 72, height: 72)
                .opacity(0.5)
            Text("Datei nicht gefunden")
                .font(.system(size: 15, weight: .semibold))
            Text("Sie wurde verschoben oder gelöscht.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Several files: icon, name, folder and size per row. Double-click opens a file.
struct FileListPreview: View {
    var files: [FilePayload]
    var open: (URL) -> Void

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(Array(files.enumerated()), id: \.offset) { index, file in
                    if index > 0 {
                        Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1).padding(.leading, 62)
                    }
                    FileRow(file: file)
                        .contentShape(.rect)
                        .onTapGesture(count: 2) { if file.exists { open(file.url) } }
                }
            }
            .padding(.vertical, 6)
        }
        .scrollIndicators(.automatic)
    }
}

struct FileRow: View {
    var file: FilePayload

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: file.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 34, height: 34)
                .opacity(file.exists ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(file.exists ? .primary : .secondary)
                Text(file.exists ? file.folder : "Nicht gefunden: \(file.folder)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if let size = file.size {
                Text(PreviewFormat.bytes(size))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else if file.isDirectory {
                Text("Ordner")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }
}

/// `QLPreviewView` for one file. Closed when the view goes away.
struct QuickLookView: NSViewRepresentable {
    var url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view: QLPreviewView = QLPreviewView(frame: .zero, style: .normal)
        view.shouldCloseWithWindow = false
        view.autostarts = true
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) as URL? != url { view.previewItem = url as NSURL }
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.close()
    }
}

enum PreviewFormat {
    /// "48 KB", "1,2 MB"
    static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file).locale(Locale(identifier: "de_DE")))
    }
}
