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

    /// True for a path on a disk that is not mounted now, so nothing is known about the item.
    public static func isOnMissingDisk(_ path: String) -> Bool {
        let components = URL(fileURLWithPath: path).pathComponents
        guard components.count > 3, components[1] == "Volumes" else { return false }
        return EntryPresence(path: "/Volumes/" + components[2]) == .missing
    }
}
