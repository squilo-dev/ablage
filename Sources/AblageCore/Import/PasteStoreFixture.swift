import Foundation
import SQLite3

/// Writes a small store in Paste 7's Core Data format (schema subset with the real column types and
/// encodings). For tests and snapshot scenes only; real data never goes through it.
public struct PasteStoreFixture: Sendable {
    /// How an item's pasteboard payload is stored, as Core Data and Paste do it.
    public enum Storage: Sendable, Hashable {
        /// 0x01 + binary plist.
        case inline
        /// 0x01 + `bvx2` (LZFSE) container.
        case compressed
        /// 0x01 + `bvxn` (LZVN, literals only) container, the variant Paste writes for small payloads.
        case lzvn
        /// 0x02 + UUID, plist in `_EXTERNAL_DATA/<UUID>`.
        case external
        /// 0x02 + UUID, but the file is missing.
        case missingExternal
    }

    public struct App: Sendable, Hashable {
        public var bundleID: String
        public var name: String
        public var iconPNG: Data?
        /// 0xAARRGGBB.
        public var rawColor: UInt32

        public init(bundleID: String, name: String, iconPNG: Data? = nil, rawColor: UInt32 = 0xFF7F_7F7F) {
            self.bundleID = bundleID
            self.name = name
            self.iconPNG = iconPNG
            self.rawColor = rawColor
        }
    }

    public struct Pinboard: Sendable, Hashable {
        public var identifier: String
        public var name: String
        /// 0xRRGGBB.
        public var colorCode: Int
        /// Tab position; the clipboard list has 0.
        public var index: Int

        public init(identifier: String, name: String, colorCode: Int, index: Int) {
            self.identifier = identifier
            self.name = name
            self.colorCode = colorCode
            self.index = index
        }
    }

    public struct Representation: Sendable, Hashable {
        public var type: String
        public var data: Data

        public init(_ type: String, _ data: Data) {
            self.type = type
            self.data = data
        }
    }

    public struct Item: Sendable, Hashable {
        public var identifier: String
        /// Paste type: 1 image, 3 file, 4 link, 5 text.
        public var rawType: Int
        public var title: String?
        public var createdAt: Date
        /// Last copy time; nil = pinned only.
        public var timestamp: Date?
        /// Pinboard identifier; nil = history only.
        public var pinboard: String?
        public var displayOrder: Int
        /// Bundle id of a fixture app.
        public var app: String?
        public var pasteboardItems: [[Representation]]
        public var storage: Storage
        public var preview: Preview

        public init(
            identifier: String, rawType: Int, title: String? = nil, createdAt: Date, timestamp: Date?,
            pinboard: String? = nil, displayOrder: Int = 0, app: String? = nil,
            pasteboardItems: [[Representation]], storage: Storage = .inline, preview: Preview = Preview()
        ) {
            self.identifier = identifier
            self.rawType = rawType
            self.title = title
            self.createdAt = createdAt
            self.timestamp = timestamp
            self.pinboard = pinboard
            self.displayOrder = displayOrder
            self.app = app
            self.pasteboardItems = pasteboardItems
            self.storage = storage
            self.preview = preview
        }
    }

    /// The `ZRAWPREVIEW` fields Paste writes. `type` defaults from `rawType`.
    public struct Preview: Sendable, Hashable {
        public var type: String?
        public var url: String?
        public var urlName: String?
        public var urlIconData: Data?
        public var urlImageData: Data?
        public var filePaths: [String]?
        public var text: String?
        public var imageSize: [Double]?

        public init(type: String? = nil, url: String? = nil, urlName: String? = nil, urlIconData: Data? = nil,
                    urlImageData: Data? = nil, filePaths: [String]? = nil, text: String? = nil, imageSize: [Double]? = nil) {
            self.type = type
            self.url = url
            self.urlName = urlName
            self.urlIconData = urlIconData
            self.urlImageData = urlImageData
            self.filePaths = filePaths
            self.text = text
            self.imageSize = imageSize
        }
    }

    public var apps: [App]
    public var pinboards: [Pinboard]
    public var items: [Item]

    public init(apps: [App] = [], pinboards: [Pinboard] = [], items: [Item] = []) {
        self.apps = apps
        self.pinboards = pinboards
        self.items = items
    }

    // MARK: Writing

    /// Writes `db.sqlite` (+ `.db_SUPPORT/_EXTERNAL_DATA`) into `directory` and returns the database URL.
    @discardableResult
    public func write(to directory: URL) throws -> URL {
        let fm = FileManager.default
        let external = directory.appendingPathComponent(".db_SUPPORT/_EXTERNAL_DATA", isDirectory: true)
        try fm.createDirectory(at: external, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("db.sqlite")
        try? fm.removeItem(at: url)

        let db = try FixtureDatabase(url: url)
        try db.exec(Self.schema)
        try db.exec("PRAGMA journal_mode = WAL")

        try db.run("INSERT INTO ZLISTENTITY (Z_PK, Z_ENT, Z_OPT, ZRAWTYPE, ZCREATEDAT, ZIDENTIFIER, ZNAME, ZRAWATTRIBUTES) VALUES (1, 5, 1, 1, 0, 'sharedPasteboardHistory', 'Zwischenablage', ?)",
                   [.blob(Data(#"{"type":"clipboard","capacity":30}"#.utf8))])
        try db.run("INSERT INTO ZLISTMETADATAENTITY (Z_PK, Z_ENT, Z_OPT, ZINDEX, ZLIST, ZIDENTIFIER) VALUES (1, 6, 1, 0, 1, 'list:sharedPasteboardHistory')")
        var listPKs: [String: Int64] = [:]
        for (offset, board) in pinboards.enumerated() {
            let pk = Int64(offset + 2)
            listPKs[board.identifier] = pk
            let attributes = #"{"colorCode":\#(board.colorCode),"type":"pinboard"}"#
            try db.run("INSERT INTO ZLISTENTITY (Z_PK, Z_ENT, Z_OPT, ZRAWTYPE, ZCREATEDAT, ZIDENTIFIER, ZNAME, ZRAWATTRIBUTES) VALUES (?, 5, 1, 2, 0, ?, ?, ?)",
                       [.int(pk), .text(board.identifier), .text(board.name), .blob(Data(attributes.utf8))])
            try db.run("INSERT INTO ZLISTMETADATAENTITY (Z_PK, Z_ENT, Z_OPT, ZINDEX, ZLIST, ZIDENTIFIER) VALUES (?, 6, 1, ?, ?, ?)",
                       [.int(pk), .int(Int64(board.index)), .int(pk), .text("list:" + board.identifier)])
        }
        var appPKs: [String: Int64] = [:]
        for (offset, app) in apps.enumerated() {
            let pk = Int64(offset + 1)
            appPKs[app.bundleID] = pk
            try db.run("INSERT INTO ZAPPLICATIONENTITY (Z_PK, Z_ENT, Z_OPT, ZRAWCOLOR, ZCREATEDAT, ZBUNDLEIDENTIFIER, ZNAME, ZRAWICON) VALUES (?, 1, 1, ?, 0, ?, ?, ?)",
                       [.int(pk), .int(Int64(app.rawColor)), .text(app.bundleID), .text(app.name), app.iconPNG.map(FixtureValue.blob) ?? .null])
        }
        for (offset, item) in items.enumerated() {
            let pk = Int64(offset + 1)
            let payload = try Self.payloadColumn(for: item, externalDirectory: external)
            try db.run("INSERT INTO ZITEMDATAENTITY (Z_PK, Z_ENT, Z_OPT, ZITEM, ZRAWPASTEBOARDITEMS) VALUES (?, 3, 1, ?, ?)",
                       [.int(pk), .int(pk), .blob(payload)])
            try db.run("""
                INSERT INTO ZITEMENTITY (Z_PK, Z_ENT, Z_OPT, ZDISPLAYORDERINPINBOARD, ZRAWTYPE, ZDATA, ZDEVICE, ZLIST,
                    ZSOURCEAPPLICATION, ZCREATEDAT, ZTIMESTAMP, ZUPDATEDAT, ZCHECKSUM, ZIDENTIFIER, ZTITLE, ZRAWPREVIEW)
                VALUES (?, 4, 1, ?, ?, ?, 1, ?, ?, ?, ?, NULL, ?, ?, ?, ?)
                """, [
                    .int(pk), .int(Int64(item.displayOrder)), .int(Int64(item.rawType)), .int(pk),
                    item.pinboard.flatMap { listPKs[$0] }.map(FixtureValue.int) ?? .null,
                    item.app.flatMap { appPKs[$0] }.map(FixtureValue.int) ?? .null,
                    .real(item.createdAt.timeIntervalSinceReferenceDate),
                    item.timestamp.map { .real($0.timeIntervalSinceReferenceDate) } ?? .null,
                    .text(String(item.identifier.reversed())), .text(item.identifier),
                    item.title.map(FixtureValue.text) ?? .null, .blob(try Self.previewPlist(for: item)),
                ])
        }
        try db.exec("PRAGMA wal_checkpoint(TRUNCATE)")
        return url
    }

    private struct EncodedPasteboardItem: Encodable {
        var types: [String]
        var dataByType: [String: Data]
    }

    static func payloadPlist(_ item: Item) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(item.pasteboardItems.map { reps in
            EncodedPasteboardItem(
                types: reps.map(\.type),
                dataByType: Dictionary(reps.map { ($0.type, $0.data) }, uniquingKeysWith: { first, _ in first })
            )
        })
    }

    static func payloadColumn(for item: Item, externalDirectory: URL) throws -> Data {
        let plist = try payloadPlist(item)
        switch item.storage {
        case .inline:
            return Data([0x01]) + plist
        case .compressed:
            return Data([0x01]) + (try (plist as NSData).compressed(using: .lzfse) as Data)
        case .lzvn:
            return Data([0x01]) + lzvnLiteralContainer(plist)
        case .external, .missingExternal:
            let name = UUID().uuidString
            if item.storage == .external {
                try plist.write(to: externalDirectory.appendingPathComponent(name))
            }
            return Data([0x02]) + Data(name.utf8) + Data([0x00])
        }
    }

    static func previewPlist(for item: Item) throws -> Data {
        let p = item.preview
        var dict: [String: Any] = ["type": p.type ?? Self.previewType(rawType: item.rawType)]
        if let url = p.url { dict["url"] = ["relative": url] }
        if let value = p.urlName { dict["urlName"] = value }
        if let value = p.urlIconData { dict["urlIconData"] = value }
        if let value = p.urlImageData { dict["urlImageData"] = value }
        if let value = p.filePaths { dict["filePaths"] = value }
        if let value = p.text {
            dict["text"] = value
            dict["textLength"] = value.count
        }
        if let value = p.imageSize { dict["imageSize"] = value }
        return try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
    }

    static func previewType(rawType: Int) -> String {
        switch rawType {
        case 1: "image"
        case 3: "files"
        case 4: "link"
        default: "text"
        }
    }

    /// An Apple `bvxn` block with an LZVN stream of literals only, followed by the `bvx$` end marker.
    static func lzvnLiteralContainer(_ data: Data) -> Data {
        var stream = Data()
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            let count = min(bytes.count - offset, 271)
            if count < 16 {
                stream.append(0xE0 | UInt8(count))
            } else {
                stream.append(0xE0)
                stream.append(UInt8(count - 16))
            }
            stream.append(contentsOf: bytes[offset..<(offset + count)])
            offset += count
        }
        stream.append(contentsOf: [0x06, 0, 0, 0, 0, 0, 0, 0])   // end of stream
        func le32(_ value: Int) -> Data {
            withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) }
        }
        return Data("bvxn".utf8) + le32(bytes.count) + le32(stream.count) + stream + Data("bvx$".utf8)
    }

    /// Tables as Paste 7.0 creates them (only those the importer reads).
    static let schema = """
        CREATE TABLE ZAPPLICATIONENTITY ( Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZRAWCOLOR INTEGER, ZCREATEDAT TIMESTAMP, ZUPDATEDAT TIMESTAMP, ZBUNDLEIDENTIFIER VARCHAR, ZNAME VARCHAR, ZRAWICON BLOB );
        CREATE TABLE ZITEMDATAENTITY ( Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZITEM INTEGER, ZRAWPASTEBOARDITEMS BLOB );
        CREATE TABLE ZITEMENTITY ( Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZDISPLAYORDERINPINBOARD INTEGER, ZRAWTYPE INTEGER, ZDATA INTEGER, ZDEVICE INTEGER, ZLIST INTEGER, ZSOURCEAPPLICATION INTEGER, ZCREATEDAT TIMESTAMP, ZTIMESTAMP TIMESTAMP, ZUPDATEDAT TIMESTAMP, ZCHECKSUM VARCHAR, ZIDENTIFIER VARCHAR, ZTITLE VARCHAR, ZRAWPREVIEW BLOB );
        CREATE TABLE ZLISTENTITY ( Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZRAWTYPE INTEGER, ZMETADATA INTEGER, ZCREATEDAT TIMESTAMP, ZUPDATEDAT TIMESTAMP, ZIDENTIFIER VARCHAR, ZNAME VARCHAR, ZRAWATTRIBUTES BLOB, ZRAWSHARERECORD BLOB );
        CREATE TABLE ZLISTMETADATAENTITY ( Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZINDEX INTEGER, ZLIST INTEGER, ZCREATEDAT TIMESTAMP, ZUPDATEDAT TIMESTAMP, ZIDENTIFIER VARCHAR );
        CREATE UNIQUE INDEX Z_ItemEntity_UNIQUE_identifier ON ZITEMENTITY (ZIDENTIFIER COLLATE BINARY ASC);
        """
}

/// Values for the fixture writer.
enum FixtureValue {
    case null, int(Int64), real(Double), text(String), blob(Data)
}

/// Minimal read-write SQLite connection for writing fixtures.
final class FixtureDatabase {
    private let handle: OpaquePointer

    init(url: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw PasteImportError.unsupportedFormat("Fixture nicht anlegbar")
        }
        handle = db
    }

    deinit {
        sqlite3_close_v2(handle)
    }

    func exec(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            throw PasteImportError.unsupportedFormat(String(cString: sqlite3_errmsg(handle)))
        }
    }

    func run(_ sql: String, _ values: [FixtureValue] = []) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw PasteImportError.unsupportedFormat(String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .null: sqlite3_bind_null(statement, index)
            case .int(let v): sqlite3_bind_int64(statement, index, v)
            case .real(let v): sqlite3_bind_double(statement, index, v)
            case .text(let v): sqlite3_bind_text(statement, index, v, -1, transient)
            case .blob(let v) where v.isEmpty: sqlite3_bind_zeroblob(statement, index, 0)
            case .blob(let v):
                _ = v.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32(v.count), transient) }
            }
        }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw PasteImportError.unsupportedFormat(String(cString: sqlite3_errmsg(handle)))
        }
    }
}
