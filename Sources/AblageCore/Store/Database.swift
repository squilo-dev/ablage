import Foundation
import SQLite3

/// A value bound to or read from SQLite.
public enum SQLValue: Sendable, Hashable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
}

public struct DatabaseError: Error, CustomStringConvertible, Sendable {
    public let code: Int32
    public let message: String
    public let sql: String?

    public var description: String {
        if let sql { return "SQLite \(code): \(message) [\(sql.prefix(120))]" }
        return "SQLite \(code): \(message)"
    }
}

/// Thin wrapper over one SQLite connection.
///
/// Not thread-safe: a `Database` belongs to one isolation domain (the main actor via `ItemStore`).
/// Statements are prepared once and cached by SQL text; the cache keeps the most recently used
/// `statementCacheLimit` statements, so SQL built with a variable number of placeholders cannot grow it forever.
final class Database {
    private struct CachedStatement {
        let handle: OpaquePointer
        var lastUse: UInt64
    }

    private var handle: OpaquePointer?
    private var statements: [String: CachedStatement] = [:]
    private var useCounter: UInt64 = 0
    private var transactionDepth = 0
    let url: URL?

    /// Maximum number of cached prepared statements.
    static let statementCacheLimit = 64
    /// The WAL file is truncated to this size when it is reset after a checkpoint.
    static let journalSizeLimit = 4 * 1024 * 1024

    /// Opens (or creates) the database at `url`. `nil` opens a private in-memory database.
    init(url: URL?) throws {
        self.url = url
        let path = url?.path ?? ":memory:"
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(path, &db, flags, nil)
        guard rc == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(db)
            throw DatabaseError(code: rc, message: message, sql: nil)
        }
        handle = db
        sqlite3_busy_timeout(db, 5_000)
        sqlite3_extended_result_codes(db, 1)
        try execute("PRAGMA foreign_keys = ON")
        if url != nil {
            // Takes effect only in a new, empty database and must come before WAL mode.
            // Existing files are converted once by `Schema.migrate` (VACUUM).
            try execute("PRAGMA auto_vacuum = INCREMENTAL")
            try execute("PRAGMA journal_mode = WAL")
            try execute("PRAGMA synchronous = NORMAL")
            try execute("PRAGMA journal_size_limit = \(Self.journalSizeLimit)")
        }
    }

    deinit {
        for statement in statements.values { sqlite3_finalize(statement.handle) }
        sqlite3_close_v2(handle)
    }

    /// Number of prepared statements in the cache (tests).
    var cachedStatementCount: Int { statements.count }

    /// True while a transaction is open on this connection.
    var isInTransaction: Bool { sqlite3_get_autocommit(handle) == 0 }

    // MARK: Execution

    /// Executes one or more SQL statements without bindings or results.
    func execute(_ sql: String) throws {
        var errorPointer: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, sql, nil, nil, &errorPointer)
        if rc != SQLITE_OK {
            let message = errorPointer.map { String(cString: $0) } ?? lastErrorMessage
            sqlite3_free(errorPointer)
            throw DatabaseError(code: rc, message: message, sql: sql)
        }
    }

    /// Runs a statement that returns no rows. Returns the number of changed rows.
    @discardableResult
    func run(_ sql: String, _ bindings: [SQLValue] = []) throws -> Int {
        let statement = try prepare(sql)
        defer { sqlite3_reset(statement); sqlite3_clear_bindings(statement) }
        try bind(bindings, to: statement, sql: sql)
        var rc = sqlite3_step(statement)
        while rc == SQLITE_ROW { rc = sqlite3_step(statement) }
        guard rc == SQLITE_DONE else { throw error(rc, sql: sql) }
        return Int(sqlite3_changes(handle))
    }

    /// Runs a query and maps every row.
    func query<T>(_ sql: String, _ bindings: [SQLValue] = [], map: (Row) throws -> T) throws -> [T] {
        let statement = try prepare(sql)
        defer { sqlite3_reset(statement); sqlite3_clear_bindings(statement) }
        try bind(bindings, to: statement, sql: sql)
        var results: [T] = []
        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw error(rc, sql: sql) }
            results.append(try map(Row(statement: statement)))
        }
        return results
    }

    /// Returns the first row mapped, or nil.
    func queryFirst<T>(_ sql: String, _ bindings: [SQLValue] = [], map: (Row) throws -> T) throws -> T? {
        try query(sql, bindings, map: map).first
    }

    /// Returns the integer in the first column of the first row.
    func scalarInt(_ sql: String, _ bindings: [SQLValue] = []) throws -> Int64? {
        try queryFirst(sql, bindings) { $0.isNull(0) ? nil : $0.int64(0) } ?? nil
    }

    var lastInsertRowID: Int64 { sqlite3_last_insert_rowid(handle) }

    // MARK: Transactions

    /// Runs `body` in a transaction. Nested calls use savepoints. Rolls back on error, including a failed
    /// COMMIT or RELEASE (constraint checked at commit, disk full), so the connection is usable afterwards.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        let depth = transactionDepth
        let savepoint = "sp\(depth)"
        if depth == 0 { try execute("BEGIN IMMEDIATE") } else { try execute("SAVEPOINT \(savepoint)") }
        transactionDepth = depth + 1
        defer { transactionDepth = depth }
        do {
            let result = try body()
            if depth == 0 { try execute("COMMIT") } else { try execute("RELEASE \(savepoint)") }
            return result
        } catch {
            if depth == 0 {
                // SQLite may already have rolled back (I/O error, disk full); then there is nothing to undo.
                if isInTransaction { try? execute("ROLLBACK") }
            } else {
                try? execute("ROLLBACK TO \(savepoint)")
                try? execute("RELEASE \(savepoint)")
            }
            throw error
        }
    }

    // MARK: Internals

    private func prepare(_ sql: String) throws -> OpaquePointer {
        useCounter &+= 1
        if let cached = statements[sql] {
            statements[sql]?.lastUse = useCounter
            return cached.handle
        }
        var statement: OpaquePointer?
        let rc = sqlite3_prepare_v3(handle, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &statement, nil)
        guard rc == SQLITE_OK, let statement else { throw error(rc, sql: sql) }
        evictStatementsIfNeeded()
        statements[sql] = CachedStatement(handle: statement, lastUse: useCounter)
        return statement
    }

    /// Finalizes the least recently used statements beyond the cache limit. A statement that is still
    /// stepping (a query whose row mapping runs another query) is never finalized.
    private func evictStatementsIfNeeded() {
        guard statements.count >= Self.statementCacheLimit else { return }
        let idle = statements.filter { sqlite3_stmt_busy($0.value.handle) == 0 }
            .sorted { $0.value.lastUse < $1.value.lastUse }
        for (sql, statement) in idle.prefix(statements.count - Self.statementCacheLimit + 1) {
            sqlite3_finalize(statement.handle)
            statements[sql] = nil
        }
    }

    private func bind(_ values: [SQLValue], to statement: OpaquePointer, sql: String) throws {
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let rc: Int32
            switch value {
            case .null:
                rc = sqlite3_bind_null(statement, index)
            case .integer(let v):
                rc = sqlite3_bind_int64(statement, index, v)
            case .real(let v):
                rc = sqlite3_bind_double(statement, index, v)
            case .text(let v):
                // Explicit byte length: text may contain U+0000, which a C string would cut off.
                var text = v
                rc = text.withUTF8 { buffer -> Int32 in
                    // An empty string may have no base address; bind "" instead of NULL.
                    guard let base = buffer.baseAddress, !buffer.isEmpty else {
                        return sqlite3_bind_text(statement, index, "", 0, sqliteTransient)
                    }
                    return base.withMemoryRebound(to: CChar.self, capacity: buffer.count) {
                        sqlite3_bind_text64(statement, index, $0, sqlite3_uint64(buffer.count), sqliteTransient, UInt8(SQLITE_UTF8))
                    }
                }
            case .blob(let v):
                rc = v.withUnsafeBytes { buffer in
                    // An empty Data has no base address; bind a zero-length blob instead of NULL.
                    if buffer.isEmpty { return sqlite3_bind_zeroblob(statement, index, 0) }
                    return sqlite3_bind_blob64(statement, index, buffer.baseAddress, sqlite3_uint64(buffer.count), sqliteTransient)
                }
            }
            guard rc == SQLITE_OK else { throw error(rc, sql: sql) }
        }
    }

    private var lastErrorMessage: String {
        handle.map { String(cString: sqlite3_errmsg($0)) } ?? "no connection"
    }

    private func error(_ code: Int32, sql: String?) -> DatabaseError {
        DatabaseError(code: code, message: lastErrorMessage, sql: sql)
    }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// One result row. Valid only inside the mapping closure.
struct Row {
    let statement: OpaquePointer

    var columnCount: Int { Int(sqlite3_column_count(statement)) }

    func columnName(_ index: Int) -> String {
        String(cString: sqlite3_column_name(statement, Int32(index)))
    }

    func isNull(_ index: Int) -> Bool {
        sqlite3_column_type(statement, Int32(index)) == SQLITE_NULL
    }

    func int64(_ index: Int) -> Int64 { sqlite3_column_int64(statement, Int32(index)) }
    func int(_ index: Int) -> Int { Int(int64(index)) }
    func double(_ index: Int) -> Double { sqlite3_column_double(statement, Int32(index)) }
    func bool(_ index: Int) -> Bool { int64(index) != 0 }

    func string(_ index: Int) -> String? {
        let i = Int32(index)
        guard let text = sqlite3_column_text(statement, i) else { return nil }
        // Length from SQLite, not the C string: text may contain U+0000.
        let count = Int(sqlite3_column_bytes(statement, i))
        return String(decoding: UnsafeBufferPointer(start: text, count: count), as: UTF8.self)
    }

    func data(_ index: Int) -> Data? {
        let i = Int32(index)
        if sqlite3_column_type(statement, i) == SQLITE_NULL { return nil }
        let count = Int(sqlite3_column_bytes(statement, i))
        guard count > 0, let bytes = sqlite3_column_blob(statement, i) else { return Data() }
        return Data(bytes: bytes, count: count)
    }

    func date(_ index: Int) -> Date? {
        isNull(index) ? nil : Date(timeIntervalSince1970: double(index))
    }

    /// Reads any column as an `SQLValue` (used for row snapshots).
    func value(_ index: Int) -> SQLValue {
        switch sqlite3_column_type(statement, Int32(index)) {
        case SQLITE_INTEGER: return .integer(int64(index))
        case SQLITE_FLOAT: return .real(double(index))
        case SQLITE_TEXT: return string(index).map(SQLValue.text) ?? .null
        case SQLITE_BLOB: return data(index).map(SQLValue.blob) ?? .null
        default: return .null
        }
    }
}

extension SQLValue {
    /// A JSON array of strings, for `IN (SELECT value FROM json_each(?))`: one statement for any number of values.
    static func jsonArray(_ strings: [String]) -> SQLValue {
        let data = (try? JSONSerialization.data(withJSONObject: strings)) ?? Data("[]".utf8)
        return .text(String(decoding: data, as: UTF8.self))
    }

    /// A JSON array of ids (`json_each`).
    static func jsonArray(_ ids: [UUID]) -> SQLValue { jsonArray(ids.map(\.uuidString)) }

    /// A JSON array of integers (`json_each` yields INTEGER values, e.g. for `seq IN (…)`).
    static func jsonArray(_ numbers: [Int64]) -> SQLValue {
        .text("[" + numbers.map(String.init).joined(separator: ",") + "]")
    }

    static func optional(_ string: String?) -> SQLValue { string.map(SQLValue.text) ?? .null }
    static func optional(_ int: Int?) -> SQLValue { int.map { .integer(Int64($0)) } ?? .null }
    static func optional(_ date: Date?) -> SQLValue { date.map { .real($0.timeIntervalSince1970) } ?? .null }
    static func date(_ date: Date) -> SQLValue { .real(date.timeIntervalSince1970) }
    static func bool(_ value: Bool) -> SQLValue { .integer(value ? 1 : 0) }
    static func int(_ value: Int) -> SQLValue { .integer(Int64(value)) }
}
