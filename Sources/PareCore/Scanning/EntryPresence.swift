import Foundation

/// Whether something sits at a path, without following a final link; an unreadable folder is not "missing".
public enum EntryPresence: Sendable, Equatable {
    case present, missing, unknown

    public init(path: String) {
        var info = stat()
        self = lstat(path, &info) == 0 ? .present : EntryPresence(lstatErrno: errno)
    }

    /// EPERM is what the Trash answers without Full Disk Access, so only "no such entry" means gone.
    public init(lstatErrno: Int32) {
        self = lstatErrno == ENOENT || lstatErrno == ENOTDIR ? .missing : .unknown
    }
}
