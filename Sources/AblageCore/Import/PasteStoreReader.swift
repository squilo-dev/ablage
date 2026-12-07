import Foundation
import SQLite3

/// Where a Paste store lives: the SQLite file and its Core Data external-data folder.
struct PasteStoreLocation: Sendable, Hashable {
    let databaseURL: URL
    let externalDataDirectory: URL

    /// Accepts the `db.sqlite` file or the folder that contains it.
    init(_ url: URL) throws {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw PasteImportError.storeNotFound(url.path)
        }
        let database = isDirectory.boolValue ? url.appendingPathComponent("db.sqlite") : url
        guard fm.fileExists(atPath: database.path) else { throw PasteImportError.storeNotFound(database.path) }
        databaseURL = database.standardizedFileURL
        // Core Data puts external records next to the store in ".<store name>_SUPPORT/_EXTERNAL_DATA".
        let storeName = database.deletingPathExtension().lastPathComponent
        externalDataDirectory = database.deletingLastPathComponent()
            .appendingPathComponent(".\(storeName)_SUPPORT", isDirectory: true)
            .appendingPathComponent("_EXTERNAL_DATA", isDirectory: true)
    }

    /// Copies the SQLite file (with `-wal` and `-shm`) into `directory`, so the given store is never opened.
    /// External data stays where it is and is only read. Returns the copy and whether it has a WAL file.
    func copyDatabase(into directory: URL) throws -> (url: URL, hasWAL: Bool) {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let target = directory.appendingPathComponent(databaseURL.lastPathComponent)
        var hasWAL = false
        for suffix in ["", "-wal", "-shm"] {
            let source = URL(fileURLWithPath: databaseURL.path + suffix)
            guard fm.fileExists(atPath: source.path) else { continue }
            let destination = URL(fileURLWithPath: target.path + suffix)
            try fm.copyItem(at: source, to: destination)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            if suffix == "-wal" { hasWAL = true }
        }
        return (target, hasWAL)
    }
}

/// Read-only access to a copy of a Paste Core Data store. Runs off the main actor.
actor PasteStoreReader {
    /// Owns the connection; closes it when the reader goes away.
    private final class Connection {
        let pointer: OpaquePointer
        init(_ pointer: OpaquePointer) { self.pointer = pointer }
        deinit { sqlite3_close_v2(pointer) }
    }

    private let connection: Connection
    private var handle: OpaquePointer { connection.pointer }
    let externalDataDirectory: URL

    /// Opens `databaseURL` read-only. Without a WAL file the database is opened as immutable
    /// (no locks, no side files); with one, read-only with WAL so recent changes are visible.
    init(databaseURL: URL, externalDataDirectory: URL, hasWAL: Bool) throws {
        var components = URLComponents()
        components.scheme = "file"
        components.path = databaseURL.path
        components.queryItems = [hasWAL ? URLQueryItem(name: "mode", value: "ro") : URLQueryItem(name: "immutable", value: "1")]
        guard let uri = components.string else { throw PasteImportError.storeNotFound(databaseURL.path) }
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil)
        guard rc == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw PasteImportError.unsupportedFormat("Datenbank lässt sich nicht öffnen (SQLite \(rc))")
        }
        connection = Connection(db)
        self.externalDataDirectory = externalDataDirectory
    }

    // MARK: Catalog

    private static let requiredColumns: [String: [String]] = [
        "ZITEMENTITY": ["Z_PK", "ZRAWTYPE", "ZIDENTIFIER", "ZCREATEDAT", "ZTIMESTAMP", "ZLIST", "ZSOURCEAPPLICATION",
                        "ZDATA", "ZRAWPREVIEW"],
        "ZITEMDATAENTITY": ["Z_PK", "ZRAWPASTEBOARDITEMS"],
        "ZLISTENTITY": ["Z_PK", "ZRAWTYPE", "ZIDENTIFIER", "ZNAME"],
        "ZAPPLICATIONENTITY": ["Z_PK", "ZBUNDLEIDENTIFIER", "ZNAME"],
    ]

    /// Lists, apps and item rows (without payloads). Throws `unsupportedFormat` when tables are missing.
    func catalog() throws -> PasteCatalog {
        var columns: [String: Set<String>] = [:]
        for table in Self.requiredColumns.keys.sorted() + ["ZLISTMETADATAENTITY"] {
            columns[table] = Set(try query("PRAGMA table_info(\(table))") { $0.string(1) }.compactMap { $0 })
        }
        for (table, required) in Self.requiredColumns.sorted(by: { $0.key < $1.key }) {
            let present = columns[table] ?? []
            guard !present.isEmpty else { throw PasteImportError.unsupportedFormat("Tabelle \(table) fehlt") }
            if let missing = required.first(where: { !present.contains($0) }) {
                throw PasteImportError.unsupportedFormat("Spalte \(table).\(missing) fehlt")
            }
        }
        func column(_ table: String, _ name: String) -> String {
            (columns[table] ?? []).contains(name) ? name : "NULL"
        }

        let hasMetadata = (columns["ZLISTMETADATAENTITY"] ?? []).isSuperset(of: ["ZLIST", "ZINDEX"])
        let indexSQL = hasMetadata ? "(SELECT MIN(m.ZINDEX) FROM ZLISTMETADATAENTITY m WHERE m.ZLIST = l.Z_PK)" : "NULL"
        let lists: [PasteList] = try query("""
            SELECT l.Z_PK, l.ZIDENTIFIER, l.ZNAME, l.ZRAWTYPE, \(column("ZLISTENTITY", "ZRAWATTRIBUTES")),
                   \(indexSQL), \(column("ZLISTENTITY", "ZCREATEDAT"))
            FROM ZLISTENTITY l ORDER BY l.Z_PK
            """) { row in
            let attributes = Self.listAttributes(row.data(4))
            return PasteList(
                pk: row.int64(0),
                identifier: row.string(1) ?? "list-\(row.int64(0))",
                name: row.string(2) ?? "",
                rawType: Int(row.int64(3)),
                attributeType: attributes.type,
                colorCode: attributes.colorCode,
                capacity: attributes.capacity,
                index: row.isNull(5) ? nil : Int(row.int64(5)),
                createdAt: row.isNull(6) ? nil : PasteStoreFormat.date(row.double(6))
            )
        }

        let iconColumn = column("ZAPPLICATIONENTITY", "ZRAWICON")
        let colorColumn = column("ZAPPLICATIONENTITY", "ZRAWCOLOR")
        let appRows = try query("SELECT Z_PK, ZBUNDLEIDENTIFIER, ZNAME, \(iconColumn), \(colorColumn) FROM ZAPPLICATIONENTITY") { row in
            PasteApp(
                pk: row.int64(0),
                bundleID: row.string(1) ?? "",
                name: PasteStoreFormat.cleanAppName(row.string(2) ?? ""),
                iconPNG: row.data(3),
                rawColor: row.isNull(4) ? nil : row.int64(4)
            )
        }
        var apps: [Int64: PasteApp] = [:]
        for app in appRows where !app.bundleID.isEmpty { apps[app.pk] = app }

        let items: [PasteItemRecord] = try query("""
            SELECT Z_PK, ZIDENTIFIER, ZRAWTYPE, \(column("ZITEMENTITY", "ZTITLE")), ZCREATEDAT, ZTIMESTAMP, ZLIST,
                   ZSOURCEAPPLICATION, \(column("ZITEMENTITY", "ZDISPLAYORDERINPINBOARD")), ZDATA
            FROM ZITEMENTITY ORDER BY COALESCE(ZTIMESTAMP, ZCREATEDAT), Z_PK
            """) { row in
            PasteItemRecord(
                pk: row.int64(0),
                identifier: row.string(1) ?? "",
                rawType: Int(row.int64(2)),
                title: row.string(3),
                createdAt: row.isNull(4) ? nil : PasteStoreFormat.date(row.double(4)),
                timestamp: row.isNull(5) ? nil : PasteStoreFormat.date(row.double(5)),
                listPK: row.isNull(6) ? nil : row.int64(6),
                appPK: row.isNull(7) ? nil : row.int64(7),
                displayOrder: Int(row.int64(8)),
                dataPK: row.isNull(9) ? nil : row.int64(9)
            )
        }
        return PasteCatalog(lists: lists, apps: apps, items: items)
    }

    private static func listAttributes(_ data: Data?) -> (type: String?, colorCode: Int?, capacity: Int?) {
        guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, nil, nil)
        }
        return (object["type"] as? String, (object["colorCode"] as? NSNumber)?.intValue,
                (object["capacity"] as? NSNumber)?.intValue)
    }

    // MARK: Payload

    /// Decodes the pasteboard payload and preview of one item.
    func content(of item: PasteItemRecord) throws -> PasteItemContent {
        let previewBlob = try query("SELECT ZRAWPREVIEW FROM ZITEMENTITY WHERE Z_PK = ?", [item.pk]) { $0.data(0) }.first ?? nil
        var blob: Data?
        if let dataPK = item.dataPK {
            blob = try query("SELECT ZRAWPASTEBOARDITEMS FROM ZITEMDATAENTITY WHERE Z_PK = ?", [dataPK]) { $0.data(0) }.first ?? nil
        }
        let directory = externalDataDirectory
        return try PastePayloadDecoder.content(pasteboardBlob: blob, previewBlob: previewBlob) { name in
            try? Data(contentsOf: directory.appendingPathComponent(name), options: .mappedIfSafe)
        }
    }

    // MARK: SQLite

    struct Row {
        let statement: OpaquePointer

        func isNull(_ index: Int32) -> Bool { sqlite3_column_type(statement, index) == SQLITE_NULL }
        func int64(_ index: Int32) -> Int64 { sqlite3_column_int64(statement, index) }
        func double(_ index: Int32) -> Double { sqlite3_column_double(statement, index) }

        func string(_ index: Int32) -> String? {
            guard !isNull(index), let text = sqlite3_column_text(statement, index) else { return nil }
            return String(cString: text)
        }

        func data(_ index: Int32) -> Data? {
            guard !isNull(index) else { return nil }
            let count = Int(sqlite3_column_bytes(statement, index))
            guard count > 0, let bytes = sqlite3_column_blob(statement, index) else { return Data() }
            return Data(bytes: bytes, count: count)
        }
    }

    private func query<T>(_ sql: String, _ bindings: [Int64] = [], map: (Row) throws -> T) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            let message = String(cString: sqlite3_errmsg(handle))
            sqlite3_finalize(statement)
            throw PasteImportError.unsupportedFormat("Abfrage fehlgeschlagen: \(message)")
        }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in bindings.enumerated() {
            sqlite3_bind_int64(statement, Int32(offset + 1), value)
        }
        var rows: [T] = []
        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else {
                throw PasteImportError.unsupportedFormat("Lesefehler: \(String(cString: sqlite3_errmsg(handle)))")
            }
            rows.append(try map(Row(statement: statement)))
        }
        return rows
    }
}
