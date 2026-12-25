import Foundation

/// Tells an item Pare put in the Trash from a later one that took over its freed name there.
/// The device number is left out: it changes each time a disk is mounted.
public struct TrashedItemIdentity: Codable, Hashable, Sendable {
    /// Nil on volumes that renumber their files (FAT, exFAT).
    let inode: UInt64?
    /// Creation time: a rename keeps it, and it tells a reused inode apart.
    let bornSeconds: Int64
    let bornNanoseconds: Int64

    /// Nil when nothing readable is at `path`; a link is not followed.
    init?(path: String) {
        guard let info = Self.status(of: path) else { return nil }
        let volume = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeSupportsPersistentIDsKey])
        inode = volume?.volumeSupportsPersistentIDs == true ? UInt64(info.st_ino) : nil
        bornSeconds = Int64(info.st_birthtimespec.tv_sec)
        bornNanoseconds = Int64(info.st_birthtimespec.tv_nsec)
    }

    func matches(path: String) -> Bool {
        guard let info = Self.status(of: path) else { return false }
        return (inode ?? UInt64(info.st_ino)) == UInt64(info.st_ino)
            && bornSeconds == Int64(info.st_birthtimespec.tv_sec)
            && bornNanoseconds == Int64(info.st_birthtimespec.tv_nsec)
    }

    fileprivate static func status(of path: String) -> stat? {
        var info = stat()
        return lstat(path, &info) == 0 ? info : nil
    }
}

/// Where a Trash move put an item, and how to recognise it there later.
struct TrashedPlacement {
    let path: String?
    let identity: TrashedItemIdentity?

    init(moving url: URL, with trashItem: (URL) throws -> URL?) throws {
        let before = TrashedItemIdentity(path: url.path)
        let device = TrashedItemIdentity.status(of: url.path)?.st_dev
        path = try trashItem(url)?.path
        // Read after the move, because a Trash on another volume gives the item a new inode.
        // Without Full Disk Access the Trash is unreadable; on the same volume the earlier reading still holds.
        identity = path.flatMap { trashed in
            TrashedItemIdentity(path: trashed) ?? (Self.device(nearest: trashed) == device ? before : nil)
        }
    }

    /// The device of the closest readable folder above `path`.
    private static func device(nearest path: String) -> dev_t? {
        var url = URL(fileURLWithPath: path)
        while url.path != "/" {
            url = url.deletingLastPathComponent()
            if let info = TrashedItemIdentity.status(of: url.path) { return info.st_dev }
        }
        return nil
    }
}
