import Foundation

/// Where Ablage keeps its database and blob files.
///
/// Resolution: `ABLAGE_DATA_DIR` (tests, snapshots, e2e) or `~/Library/Application Support/Ablage/`.
public struct DataLocation: Sendable, Hashable {
    public let root: URL

    public init(root: URL) {
        self.root = root.standardizedFileURL
    }

    public var databaseURL: URL { root.appendingPathComponent("ablage.sqlite") }
    public var blobsDirectory: URL { root.appendingPathComponent("blobs", isDirectory: true) }

    /// The default location for the running process (honours `ABLAGE_DATA_DIR`).
    public static func resolve(environment: AblageEnvironment = .current) -> DataLocation {
        if let custom = environment.dataDirectory { return DataLocation(root: custom) }
        return DataLocation(root: defaultRoot)
    }

    public static var defaultRoot: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("Ablage", isDirectory: true)
    }

    /// Creates the root and blob directories if needed. The root is private to the user (0700),
    /// because it holds the clipboard history.
    public func prepare() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: blobsDirectory, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
    }
}
