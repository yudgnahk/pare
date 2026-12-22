import Darwin
import Foundation

/// Removes one item for good, after `CleanupEngine`'s gates; it re-checks what can change in between.
public struct PermanentCacheDeletion: Sendable {
    private let removeItem: @Sendable (URL) throws -> Void
    /// Paths of every mounted volume; nil when unknown, which refuses the delete.
    private let mountPoints: @Sendable () -> [String]?

    public init(
        removeItem: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) },
        mountPoints: @escaping @Sendable () -> [String]? = { PermanentCacheDeletion.systemMountPoints() }
    ) {
        self.removeItem = removeItem
        self.mountPoints = mountPoints
    }

    /// Nil when the item is gone. Never retries and never falls back to the Trash.
    func delete(_ url: URL) -> CleanupError? {
        guard let mounts = mountPoints(), !ScanPolicy.holdsMountPoint(url, mountPoints: mounts) else {
            return .mountPointBlocked(url.path)
        }
        // Last, so as little as possible can change between this check and the delete.
        guard !ScanPolicy.hasSymbolicLinkComponent(atPath: url.path) else { return .symbolicLinkBlocked(url.path) }
        do {
            try removeItem(url)
            return nil
        } catch {
            return .permanentDeleteFailed(url.path, error, mayBePartial: !Self.isIntactFile(url))
        }
    }

    /// A single file is either deleted or untouched; a folder may have lost some of its contents.
    private static func isIntactFile(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) != S_IFDIR
    }

    /// `MNT_NOWAIT` so an unreachable network volume cannot stall a cleanup.
    public static func systemMountPoints() -> [String]? {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return nil }
        // Spare room for a volume mounted between the two calls; a full buffer may be truncated.
        var volumes = Array(repeating: statfs(), count: Int(count) + 8)
        let filled = getfsstat(&volumes, Int32(volumes.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        guard filled > 0, Int(filled) < volumes.count else { return nil }
        return volumes.prefix(Int(filled)).map { volume in
            withUnsafeBytes(of: volume.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
    }
}
