import CryptoKit
import Foundation
import Synchronization

/// Reference to a content-addressed blob file (lowercase sha256 hex of its bytes).
public struct BlobRef: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }
}

/// How a payload is stored: inline in the database or as a blob file.
public enum PayloadStorage: Hashable, Sendable {
    case inline(Data)
    case blob(BlobRef)
}

/// Content-addressed files under `<data dir>/blobs/<first 2 hex>/<sha256>`.
///
/// Thread-safe: writes are atomic (temp file + rename) and idempotent. Reusing an existing file and deleting
/// one run under a lock, so garbage collection cannot delete a file between "exists" and "touch".
///
/// Leases: a capture writes its blobs before its row exists. `write(_:lease: true)` registers the ref (in the
/// same locked step as the existence check) until the store calls `release(_:)` after committing the row;
/// leased files are never deleted. This lets the store delete files of deleted rows without a grace period.
public final class BlobStore: Sendable {
    /// Payloads up to this size are stored inline in SQLite.
    public static let inlineThreshold = 16 * 1024
    /// Temp files of interrupted writes (crash, disk full) older than this are deleted by the GC.
    public static let staleTempFileAge: TimeInterval = 3600

    public let directory: URL
    /// Lease counts per ref. Also the lock for reuse and delete.
    private let leases = Mutex<[BlobRef: Int]>([:])

    public init(directory: URL) {
        self.directory = directory
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public func url(for ref: BlobRef) -> URL {
        let name = ref.rawValue
        return directory
            .appendingPathComponent(String(name.prefix(2)), isDirectory: true)
            .appendingPathComponent(name)
    }

    public func contains(_ ref: BlobRef) -> Bool {
        FileManager.default.fileExists(atPath: url(for: ref).path)
    }

    /// Writes `data` as a blob file (no-op if it already exists) and returns its ref.
    /// With `lease`, the file is protected from deletion until `release(_:)` is called for the ref.
    @discardableResult
    public func write(_ data: Data, lease: Bool = false) throws -> BlobRef {
        let ref = BlobRef(rawValue: Self.sha256Hex(data))
        let target = url(for: ref)
        let fm = FileManager.default
        let exists = leases.withLock { counts in
            if lease { counts[ref, default: 0] += 1 }
            guard Self.isFile(target.path) else { return false }
            // Refresh mtime so the GC grace period protects a blob that is about to be referenced again.
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
            return true
        }
        if exists { return ref }
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let temp = target.deletingLastPathComponent().appendingPathComponent(".\(ref.rawValue).\(UUID().uuidString).tmp")
            do {
                try data.write(to: temp)
                try fm.moveItem(at: temp, to: target)
            } catch {
                try? fm.removeItem(at: temp)
                if !Self.isFile(target.path) { throw error }
            }
        } catch {
            if lease { release([ref]) }
            throw error
        }
        return ref
    }

    /// A regular file (a directory in the place of a blob is not one).
    private static func isFile(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    /// Stores small payloads inline and large ones as blob files (leased, see `write(_:lease:)`).
    public func store(_ data: Data, lease: Bool = false) throws -> PayloadStorage {
        if data.count <= Self.inlineThreshold { return .inline(data) }
        return .blob(try write(data, lease: lease))
    }

    /// Ends one lease per ref (a ref written twice is released twice).
    public func release(_ refs: [BlobRef]) {
        guard !refs.isEmpty else { return }
        leases.withLock { counts in
            for ref in refs {
                let left = (counts[ref] ?? 0) - 1
                counts[ref] = left > 0 ? left : nil
            }
        }
    }

    /// True while a capture holds a lease on the ref.
    public func isLeased(_ ref: BlobRef) -> Bool {
        leases.withLock { $0[ref] != nil }
    }

    /// Deletes the given files at once (no grace period) unless they are leased. The caller makes sure that
    /// nothing references them. Returns what was removed.
    @discardableResult
    public func removeUnlessLeased(_ refs: Set<BlobRef>) -> CollectionResult {
        var result = CollectionResult(removedFiles: 0, removedBytes: 0)
        let fm = FileManager.default
        for ref in refs {
            let path = url(for: ref).path
            leases.withLock { counts in
                guard counts[ref] == nil,
                      let size = (try? fm.attributesOfItem(atPath: path))?[.size] as? Int,
                      (try? fm.removeItem(atPath: path)) != nil else { return }
                result.removedFiles += 1
                result.removedBytes += size
            }
        }
        return result
    }

    public func data(for ref: BlobRef) -> Data? {
        try? Data(contentsOf: url(for: ref), options: .mappedIfSafe)
    }

    public func data(for storage: PayloadStorage) -> Data? {
        switch storage {
        case .inline(let data): return data
        case .blob(let ref): return data(for: ref)
        }
    }

    public struct FileInfo: Sendable {
        public let ref: BlobRef
        public let size: Int
        public let modified: Date
    }

    /// All blob files currently on disk.
    public func allFiles() -> [FileInfo] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return [] }
        var result: [FileInfo] = []
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let name = url.lastPathComponent
            guard name.count == 64 else { continue }
            result.append(FileInfo(
                ref: BlobRef(rawValue: name),
                size: values.fileSize ?? 0,
                modified: values.contentModificationDate ?? .distantPast
            ))
        }
        return result
    }

    /// Temp files of writes in progress or interrupted (`.<sha256>.<uuid>.tmp`).
    public func tempFiles() -> [(url: URL, size: Int, modified: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys) else { return [] }
        var result: [(url: URL, size: Int, modified: Date)] = []
        for case let url as URL in enumerator where url.lastPathComponent.hasPrefix(".") && url.pathExtension == "tmp" {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            result.append((url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast))
        }
        return result
    }

    /// Bytes on disk, including temp files.
    public func totalSize() -> Int {
        allFiles().reduce(0) { $0 + $1.size } + tempFiles().reduce(0) { $0 + $1.size }
    }

    public struct CollectionResult: Sendable, Hashable {
        public var removedFiles: Int
        public var removedBytes: Int

        public init(removedFiles: Int, removedBytes: Int) {
            self.removedFiles = removedFiles
            self.removedBytes = removedBytes
        }
    }

    /// Deletes blob files not in `referenced`. Files modified within `gracePeriod` are kept (another process
    /// may have written them for a row it has not inserted yet), leased files always. Also deletes temp files
    /// of interrupted writes older than `staleTempFileAge`.
    public func collectGarbage(referenced: Set<BlobRef>, gracePeriod: TimeInterval, now: Date = Date()) -> CollectionResult {
        var result = CollectionResult(removedFiles: 0, removedBytes: 0)
        let fm = FileManager.default
        for file in allFiles() where !referenced.contains(file.ref) {
            guard now.timeIntervalSince(file.modified) >= gracePeriod else { continue }
            let path = url(for: file.ref).path
            leases.withLock { counts in
                guard counts[file.ref] == nil else { return }
                // Re-check under the lock: a capture may have just touched the file to reuse it.
                let modified = (try? fm.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? .distantPast
                guard now.timeIntervalSince(modified) >= gracePeriod, (try? fm.removeItem(atPath: path)) != nil else { return }
                result.removedFiles += 1
                result.removedBytes += file.size
            }
        }
        for temp in tempFiles() where now.timeIntervalSince(temp.modified) >= Self.staleTempFileAge {
            if (try? fm.removeItem(at: temp.url)) != nil {
                result.removedFiles += 1
                result.removedBytes += temp.size
            }
        }
        return result
    }
}
