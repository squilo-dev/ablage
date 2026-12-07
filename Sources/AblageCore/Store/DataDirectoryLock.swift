import Darwin
import Foundation

/// Advisory lock on `<data dir>/ablage.lock`. Every open `ItemStore` holds it shared, so another process can
/// tell that the data dir is in use: the command line import refuses to write while Ablage runs, because the
/// running app would not see the new pinboards and items.
final class DataDirectoryLock: Sendable {
    private let descriptor: Int32

    /// Opens the lock file and takes a shared lock. Nil when the file cannot be opened (the store still works).
    init?(location: DataLocation) {
        let fd = open(location.lockURL.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_SH | LOCK_NB) == 0 else {
            close(fd)
            return nil
        }
        descriptor = fd
    }

    deinit {
        close(descriptor)
    }
}

extension DataLocation {
    public var lockURL: URL { root.appendingPathComponent("ablage.lock") }

    /// True when an open store (this or another process, such as the running app) uses this data dir.
    public func isInUse() -> Bool {
        let fd = open(lockURL.path, O_RDWR | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return flock(fd, LOCK_EX | LOCK_NB) != 0
    }
}
