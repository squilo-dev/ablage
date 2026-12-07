import AblageCore
import AppKit
import UniformTypeIdentifiers

extension UTType {
    /// Private drag type with the dragged item ids (one UUID per line). Drop targets inside Ablage
    /// (pinboard tabs, reordering) read it.
    public static let ablageItemIDs = UTType(exportedAs: "local.ablage.item-ids", conformingTo: .data)
}

/// Pasteboard content for dragging cards out of the panel (SPEC §5): every stored representation,
/// images additionally as a file, plus the private id type.
@MainActor
enum DragPasteboard {
    static func items(for ids: [ItemID], store: ItemStore) -> [NSPasteboardItem] {
        var result: [NSPasteboardItem] = []
        for item in store.items(ids) {
            guard let snapshot = store.snapshot(of: item.id) else { continue }
            for (index, part) in snapshot.items.enumerated() {
                let pasteboardItem = NSPasteboardItem()
                for rep in part.representations
                where !PasteboardTypes.promiseTypes.contains(rep.type) && rep.type != PasteboardTypes.marker {
                    pasteboardItem.setData(rep.data, forType: NSPasteboard.PasteboardType(rep.type))
                }
                if index == 0, item.kind == .image, let file = DragFiles.imageFile(for: item, store: store) {
                    pasteboardItem.setString(file.absoluteString, forType: .fileURL)
                }
                result.append(pasteboardItem)
            }
        }
        if let first = result.first {
            first.setString(ids.map(\.uuidString).joined(separator: "\n"),
                            forType: NSPasteboard.PasteboardType(UTType.ablageItemIDs.identifier))
        }
        return result
    }

    /// Reads dragged item ids from data of type `UTType.ablageItemIDs`.
    nonisolated static func itemIDs(from data: Data) -> [ItemID] {
        String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { UUID(uuidString: String($0)) }
    }
}

/// Temporary files for images (drag as file, ⌘O, share). Kept in `$TMPDIR/Ablage-Export/<item id>/`.
enum DragFiles {
    static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Ablage-Export", isDirectory: true)
    }

    /// Writes the item's image to a file named after its title. TIFF and other raw formats become PNG.
    @MainActor
    static func imageFile(for item: ClipItem, store: ItemStore) -> URL? {
        guard item.kind == .image, let image = store.primaryImage(of: item.id) else { return nil }
        let passThrough: [String: String] = [
            PasteboardTypes.png: "png", PasteboardTypes.jpeg: "jpg", PasteboardTypes.heic: "heic",
            PasteboardTypes.pdf: "pdf", "com.compuserve.gif": "gif",
        ]
        var data = image.data
        var ext = passThrough[image.type] ?? "png"
        if passThrough[image.type] == nil {
            guard let rep = NSBitmapImageRep(data: image.data),
                  let png = rep.representation(using: .png, properties: [:]) else { return nil }
            data = png
            ext = "png"
        }
        let folder = directory.appendingPathComponent(item.id.uuidString, isDirectory: true)
        let url = folder.appendingPathComponent(fileName(for: item)).appendingPathExtension(ext)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    static func fileName(for item: ClipItem) -> String {
        let raw = item.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = raw.isEmpty ? item.kind.displayName : raw
        let cleaned = name.map { "/:\\".contains($0) ? "-" : $0 }
        return String(String(cleaned).prefix(80))
    }

    /// Removes old export files (at launch).
    static func cleanUp() {
        try? FileManager.default.removeItem(at: directory)
    }
}
