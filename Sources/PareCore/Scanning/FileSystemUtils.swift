import Foundation

/// Allocated bytes, regular-file count and newest modification date for a directory subtree.
/// Bytes counted by a folder walk, and whether the walk reached the end.
public struct DirectorySizeResult: Sendable, Equatable {
    public let bytes: Int64
    public let isComplete: Bool

    public init(bytes: Int64, isComplete: Bool) {
        self.bytes = bytes
        self.isComplete = isComplete
    }
}

public struct DirectoryUsage: Sendable {
    public let allocatedBytes: Int64
    public let itemCount: Int
    public let newestModification: Date?
    public let isPartial: Bool

    public init(allocatedBytes: Int64, itemCount: Int, newestModification: Date?, isPartial: Bool = false) {
        self.allocatedBytes = allocatedBytes
        self.itemCount = itemCount
        self.newestModification = newestModification
        self.isPartial = isPartial
    }
}

public enum FileSystemUtils {
    /// Compares two dot-separated version strings component-by-component.
    /// Non-numeric or missing components are treated as 0.
    public static func compareVersionStrings(_ a: String, _ b: String) -> ComparisonResult {
        compareVersionComponents(
            a.split(separator: ".").map { Int($0) ?? 0 },
            b.split(separator: ".").map { Int($0) ?? 0 }
        )
    }

    /// Compares numeric version component arrays; missing components are 0.
    /// The single comparison loop backing every version check (rules parse
    /// their own components, e.g. VS Code extension directory names).
    public static func compareVersionComponents(_ a: [Int], _ b: [Int]) -> ComparisonResult {
        let count = max(a.count, b.count)
        for i in 0..<count {
            let va = i < a.count ? a[i] : 0
            let vb = i < b.count ? b[i] : 0
            if va < vb { return .orderedAscending }
            if va > vb { return .orderedDescending }
        }
        return .orderedSame
    }

    public static func directorySize(url: URL) -> Int64 {
        measureDirectory(url: url).usage.allocatedBytes
    }

    /// Entries walked between clock reads; reading the clock per entry would dominate small-file trees.
    static let deadlineCheckInterval = 256

    /// Allocated size, stopping at `deadline`; an unfinished walk keeps the bytes counted so far.
    public static func directorySize(at url: URL, deadline: Date?, now: @escaping () -> Date = { Date() }) -> DirectorySizeResult {
        directorySize(at: url, deadline: deadline, now: now, checkEvery: deadlineCheckInterval)
    }

    static func directorySize(at url: URL, deadline: Date?, now: @escaping () -> Date, checkEvery: Int) -> DirectorySizeResult {
        let walk = measureDirectory(
            url: url,
            deadline: deadline.map { (date: $0, now: now, checkEvery: max(1, checkEvery)) }
        )
        return DirectorySizeResult(bytes: walk.usage.allocatedBytes, isComplete: walk.finished)
    }

    /// How a walk recognises folders that belong to another mounted volume; it never enters them.
    public enum MountPointCheck: Sendable {
        /// The mount status the file system reports.
        case fileSystem
        /// Test override: also skips the directories the closure flags.
        case custom(@Sendable (URL) -> Bool)

        fileprivate var folderFilter: DirectorySizeWalk.FolderFilter? {
            guard case .custom(let predicate) = self else { return nil }
            return { path in
                predicate(URL(fileURLWithPath: path.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }, isDirectory: true))
            }
        }
    }

    /// Allocated bytes, regular-file count and newest modification, in one enumerator pass
    /// (avoids walking large trees twice for the Disk Analyzer's size + item-count + date columns).
    /// Other volumes are skipped, so they are never double-counted.
    public static func directoryUsage(url: URL, mountPoints: MountPointCheck = .fileSystem) -> DirectoryUsage {
        measureDirectory(url: url, mountPoints: mountPoints).usage
    }

    /// True when `url` is the root of a mounted volume (external, network, or an APFS sibling like `/System/Volumes/Data`).
    public static let isVolumeRoot: @Sendable (URL) -> Bool = { url in
        (try? url.resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true
    }

    /// Folders in `/` that lead back to `/`: sizing one would count the whole disk again.
    private static let rootAliasNames: Set<String> = [".nofollow", ".resolve"]

    /// Compares names, because Foundation keeps the trailing slash in the path of `/.nofollow/`.
    public static func isRootAlias(_ url: URL) -> Bool {
        rootAliasNames.contains(url.lastPathComponent) && url.deletingLastPathComponent().path == "/"
    }

    /// `finished` is false when the walk stopped early: cancelled, or past its deadline.
    private static func measureDirectory(
        url: URL,
        mountPoints: MountPointCheck = .fileSystem,
        deadline: (date: Date, now: () -> Date, checkEvery: Int)? = nil
    ) -> (usage: DirectoryUsage, finished: Bool) {
        let walk = DirectorySizeWalk(root: url.path, skipsFolder: mountPoints.folderFilter)
        let (totals, finished) = walk.run { visited in
            // Checked on every entry so a cancelled walk of a huge tree stops promptly.
            if Task.isCancelled { return true }
            guard let deadline, visited % deadline.checkEvery == 0 else { return false }
            return deadline.now() >= deadline.date
        }
        let usage = DirectoryUsage(
            allocatedBytes: totals.bytes,
            itemCount: totals.files,
            newestModification: totals.newest.map(BulkDirectoryReader.date(from:)),
            isPartial: totals.isPartial || !finished || Task.isCancelled
        )
        return (usage, finished)
    }

    /// Bytes actually allocated on disk for a file.
    /// Prefers `totalFileAllocatedSize` so sparse files (e.g. Docker.raw) report real usage,
    /// not the huge logical capacity. Matches `FileSystemTraversal` sizing.
    public static func fileSize(url: URL) -> Int64 {
        guard let vals = try? url.resourceValues(
            forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey]
        ) else { return 0 }
        return allocatedBytes(from: vals)
    }

    /// Logical size (EOF) — may be much larger than disk usage for sparse files.
    public static func logicalFileSize(url: URL) -> Int64 {
        guard let vals = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = vals.fileSize else { return 0 }
        return Int64(size)
    }

    fileprivate static func allocatedBytes(from values: URLResourceValues) -> Int64 {
        if let allocated = values.totalFileAllocatedSize {
            return Int64(allocated)
        }
        return Int64(values.fileSize ?? 0)
    }
}
