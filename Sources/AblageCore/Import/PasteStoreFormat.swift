import Foundation

// What Paste 7 keeps in its Core Data store, as far as the import needs it. See docs/IMPORT.md.

/// Paste's item type (`ZITEMENTITY.ZRAWTYPE`, and the `type` string in `ZRAWPREVIEW`).
enum PasteItemType: Sendable, Hashable {
    case text, image, file, link, color, unknown

    /// Raw values seen in Paste 7.0: 1 image, 3 file, 4 link, 5 text. 2 = colour is inferred (no sample).
    init(rawType: Int) {
        switch rawType {
        case 1: self = .image
        case 2: self = .color
        case 3: self = .file
        case 4: self = .link
        case 5: self = .text
        default: self = .unknown
        }
    }

    /// The `type` string of the preview plist ("text", "image", "files", "link"; "color" inferred).
    init?(previewType: String?) {
        switch previewType?.lowercased() {
        case "text": self = .text
        case "image": self = .image
        case "file", "files": self = .file
        case "link": self = .link
        case "color", "colour": self = .color
        default: return nil
        }
    }

    /// The preview type wins over the raw number: it is self-describing.
    init(rawType: Int, previewType: String?) {
        self = PasteItemType(previewType: previewType) ?? PasteItemType(rawType: rawType)
    }

    var itemKind: ItemKind? {
        switch self {
        case .text: .text
        case .image: .image
        case .file: .file
        case .link: .link
        case .color: .color
        case .unknown: nil
        }
    }
}

enum PasteStoreFormat {
    /// Paste's private marker on pasteboards it wrote itself. Not imported: it means nothing to Ablage.
    static let ownMarkerType = "com.wiheads.paste"

    /// Core Data timestamps are seconds since 2001-01-01.
    static func date(_ seconds: Double?) -> Date? {
        seconds.map { Date(timeIntervalSinceReferenceDate: $0) }
    }

    /// `ZAPPLICATIONENTITY.ZRAWCOLOR` is 0xAARRGGBB. Paste uses 0xFF7F7F7F for apps without own colour;
    /// that maps to Ablage's neutral header (nil), which adapts to dark mode.
    static func headerColorHex(rawColor: Int64?) -> String? {
        guard let rawColor, rawColor > 0 else { return nil }
        let value = UInt32(truncatingIfNeeded: rawColor)
        guard value >> 24 != 0 else { return nil }
        let rgb = value & 0xFF_FFFF
        guard rgb != 0x7F_7F7F else { return nil }
        return String(format: "#%06X", rgb)
    }

    /// `ZLISTENTITY.ZRAWATTRIBUTES` `colorCode` is 0xRRGGBB.
    static func hex(colorCode: Int) -> String {
        String(format: "#%06X", colorCode & 0xFF_FFFF)
    }

    /// Ablage's colour for a Paste pinboard. Paste's eight colours map by name, because
    /// the nearest palette colour is wrong for two of them: Paste's pink is nearer to red, its blue nearer to teal.
    /// Other codes fall back to the nearest colour.
    static func pinboardColor(colorCode: Int) -> PinboardColor {
        switch colorCode & 0xFF_FFFF {
        case 0xF0_554D: .red
        case 0xFA_9214: .orange
        case 0xFA_B700: .yellow
        case 0x52_CC64: .green
        case 0x62_A9F5: .blue
        case 0xB6_63E0: .purple
        case 0xFA_506F: .pink
        case 0x8F_8F93: .gray
        default: PinboardColor.closest(toHex: hex(colorCode: colorCode))
        }
    }

    /// App names may contain invisible format characters (soft hyphen in "System\u{AD}informationen",
    /// a left-to-right mark before "WhatsApp"). They break search, so they are removed.
    static func cleanAppName(_ name: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: name.unicodeScalars.filter { $0.properties.generalCategory != .format })
        return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A list in `ZLISTENTITY`: the clipboard history or a pinboard.
struct PasteList: Sendable, Hashable {
    var pk: Int64
    var identifier: String
    var name: String
    /// 1 = clipboard history, 2 = pinboard.
    var rawType: Int
    /// `type` in the attributes JSON: "clipboard" or "pinboard".
    var attributeType: String?
    /// 0xRRGGBB, pinboards only.
    var colorCode: Int?
    /// Clipboard only: history retention in days (Paste "Keep History").
    var capacity: Int?
    /// Tab position (`ZLISTMETADATAENTITY.ZINDEX`).
    var index: Int?
    var createdAt: Date?

    var isPinboard: Bool {
        if let attributeType { return attributeType == "pinboard" }
        return rawType == 2
    }
}

/// A source app in `ZAPPLICATIONENTITY`.
struct PasteApp: Sendable, Hashable {
    var pk: Int64
    var bundleID: String
    var name: String
    /// PNG, 256 × 256 px in Paste 7.
    var iconPNG: Data?
    var rawColor: Int64?
}

/// One row of `ZITEMENTITY` without its payload.
struct PasteItemRecord: Sendable, Hashable {
    var pk: Int64
    var identifier: String
    var rawType: Int
    var title: String?
    var createdAt: Date?
    /// Last copy time. Nil means the item is not in the history (pinned only).
    var timestamp: Date?
    /// Pinboard (`ZLIST`); nil for history-only items.
    var listPK: Int64?
    var appPK: Int64?
    /// Position inside the pinboard (ascending).
    var displayOrder: Int
    /// Row in `ZITEMDATAENTITY`.
    var dataPK: Int64?
}

/// Everything the importer needs from a Paste store, payloads excluded.
struct PasteCatalog: Sendable {
    var lists: [PasteList]
    var apps: [Int64: PasteApp]
    var items: [PasteItemRecord]

    var pinboards: [PasteList] {
        lists.filter(\.isPinboard).sorted { ($0.index ?? Int.max, $0.pk) < ($1.index ?? Int.max, $1.pk) }
    }

    func list(_ pk: Int64?) -> PasteList? {
        guard let pk else { return nil }
        return lists.first { $0.pk == pk }
    }
}

/// The decoded payload of one item.
struct PasteItemContent: Sendable {
    var snapshot: PasteboardSnapshot
    var preview: PastePreview?
    /// Types listed without data (lazy types Paste never stored).
    var typesWithoutData: Int
}

/// The parts of `ZITEMENTITY.ZRAWPREVIEW` (a binary plist, Swift `Codable`) the import uses.
struct PastePreview: Decodable, Sendable, Hashable {
    var type: String?
    /// Link items: the parsed URL (`url.relative`), page title, favicon and preview image.
    var url: String?
    var urlName: String?
    var urlIconData: Data?
    var urlImageData: Data?
    /// Image items: point size `[width, height]`.
    var imageSize: [Double]?
    /// File items: the paths at copy time (the pasteboard itself holds file reference URLs).
    var filePaths: [String]?

    private enum CodingKeys: String, CodingKey {
        case type, url, urlName, urlIconData, urlImageData, imageSize, filePaths
    }

    private struct EncodedURL: Decodable {
        var relative: String
    }

    init(type: String? = nil, url: String? = nil, urlName: String? = nil, urlIconData: Data? = nil,
         urlImageData: Data? = nil, imageSize: [Double]? = nil, filePaths: [String]? = nil) {
        self.type = type
        self.url = url
        self.urlName = urlName
        self.urlIconData = urlIconData
        self.urlImageData = urlImageData
        self.imageSize = imageSize
        self.filePaths = filePaths
    }

    /// Lenient: a field of an unexpected shape is dropped, the rest is kept.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try? c.decodeIfPresent(String.self, forKey: .type)
        url = (try? c.decodeIfPresent(EncodedURL.self, forKey: .url))?.relative
            ?? (try? c.decodeIfPresent(String.self, forKey: .url)) ?? nil
        urlName = try? c.decodeIfPresent(String.self, forKey: .urlName)
        urlIconData = try? c.decodeIfPresent(Data.self, forKey: .urlIconData)
        urlImageData = try? c.decodeIfPresent(Data.self, forKey: .urlImageData)
        imageSize = try? c.decodeIfPresent([Double].self, forKey: .imageSize)
        filePaths = try? c.decodeIfPresent([String].self, forKey: .filePaths)
    }

    /// `filePaths` as file URLs (plain paths or `file://` URLs).
    var fileURLs: [URL] {
        (filePaths ?? []).compactMap { path in
            if path.hasPrefix("file:") { return URL(string: path).flatMap { $0.isFileURL ? $0 : nil } }
            return path.hasPrefix("/") ? URL(fileURLWithPath: path) : nil
        }
    }
}
