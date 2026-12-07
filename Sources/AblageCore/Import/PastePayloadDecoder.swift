import Foundation

/// Why an item's payload could not be read. The `reason` is shown (counted) in the import report.
enum PastePayloadError: Error, Equatable, Sendable {
    case missingData
    case missingExternalFile(String)
    case undecodable(String)

    var reason: String {
        switch self {
        case .missingData: "Daten fehlen"
        case .missingExternalFile: "externe Datei fehlt"
        case .undecodable: "unbekanntes Format"
        }
    }
}

/// Decodes Paste's binary columns. Pure and thread-safe.
///
/// `ZITEMDATAENTITY.ZRAWPASTEBOARDITEMS` is a Core Data "external storage" attribute:
/// - first byte 0x01: the value follows inline;
/// - first byte 0x02: the value lives in `.db_SUPPORT/_EXTERNAL_DATA/<UUID>`, the UUID follows as
///   NUL-terminated ASCII.
/// The value itself is a binary plist, optionally compressed with Apple's LZFSE/LZVN container
/// (`bvx2`, `bvxn`, `bvx-` blocks, ending in `bvx$`). The plist is an array with one dictionary per
/// pasteboard item: `types` (ordered type list) and `dataByType` (type → data).
enum PastePayloadDecoder {
    private struct PasteboardItem: Decodable {
        var types: [String]
        var dataByType: [String: Data]
    }

    /// Resolves the external-storage wrapper. `externalData` loads `_EXTERNAL_DATA/<name>`.
    static func unwrap(_ blob: Data, externalData: (String) throws -> Data?) throws -> Data {
        guard let tag = blob.first else { throw PastePayloadError.missingData }
        let body = blob.dropFirst()
        switch tag {
        case 0x01:
            return Data(body)
        case 0x02:
            let nameBytes = body.prefix { $0 != 0 }
            guard let name = String(data: Data(nameBytes), encoding: .ascii), isSafeFileName(name) else {
                throw PastePayloadError.undecodable("Verweis auf externe Datei unlesbar")
            }
            guard let data = try externalData(name) else { throw PastePayloadError.missingExternalFile(name) }
            return data
        default:
            // Stores written without the external-storage marker.
            return blob
        }
    }

    /// Undoes the `bvx` compression container if present.
    static func decompressIfNeeded(_ data: Data) throws -> Data {
        guard data.starts(with: Data("bvx".utf8)) else { return data }
        do {
            return try (data as NSData).decompressed(using: .lzfse) as Data
        } catch {
            throw PastePayloadError.undecodable("Dekomprimierung fehlgeschlagen")
        }
    }

    /// The pasteboard items of an item. Representations follow `types` order; data without a listed type
    /// is appended. Paste's own marker type is dropped.
    static func snapshot(fromPlist data: Data) throws -> (snapshot: PasteboardSnapshot, typesWithoutData: Int) {
        let decoded: [PasteboardItem]
        do {
            decoded = try PropertyListDecoder().decode([PasteboardItem].self, from: data)
        } catch {
            throw PastePayloadError.undecodable("Pasteboard-Liste unlesbar")
        }
        var missing = 0
        var items: [PasteboardSnapshot.Item] = []
        for entry in decoded {
            var reps: [PasteboardSnapshot.Representation] = []
            var seen = Set<String>()
            for type in entry.types where seen.insert(type).inserted {
                guard let payload = entry.dataByType[type] else {
                    missing += 1
                    continue
                }
                reps.append(.init(type: type, data: payload))
            }
            for type in entry.dataByType.keys.sorted() where !seen.contains(type) {
                reps.append(.init(type: type, data: entry.dataByType[type]!))
            }
            reps.removeAll { $0.type == PasteStoreFormat.ownMarkerType }
            if !reps.isEmpty { items.append(PasteboardSnapshot.Item(representations: reps)) }
        }
        return (PasteboardSnapshot(items: items), missing)
    }

    /// Full decode of `ZRAWPASTEBOARDITEMS`.
    static func content(
        pasteboardBlob: Data?,
        previewBlob: Data?,
        externalData: (String) throws -> Data?
    ) throws -> PasteItemContent {
        guard let pasteboardBlob, !pasteboardBlob.isEmpty else { throw PastePayloadError.missingData }
        let plist = try decompressIfNeeded(try unwrap(pasteboardBlob, externalData: externalData))
        let (snapshot, missing) = try snapshot(fromPlist: plist)
        return PasteItemContent(snapshot: snapshot, preview: preview(from: previewBlob), typesWithoutData: missing)
    }

    /// `ZRAWPREVIEW`: a binary plist, sometimes wrapped like the payload. Nil when unreadable.
    static func preview(from blob: Data?) -> PastePreview? {
        guard let blob, !blob.isEmpty else { return nil }
        var data = blob
        if blob.first == 0x01 || blob.first == 0x02 {
            guard let unwrapped = try? unwrap(blob, externalData: { _ in nil }) else { return nil }
            data = unwrapped
        }
        guard let plain = try? decompressIfNeeded(data) else { return nil }
        return try? PropertyListDecoder().decode(PastePreview.self, from: plain)
    }

    /// External file names are Core Data UUIDs; reject anything that could leave the directory.
    static func isSafeFileName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 128 && !name.contains("/") && !name.hasPrefix(".")
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}
