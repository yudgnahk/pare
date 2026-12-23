import Foundation

// MARK: - Go caches recognised by content

extension ScanPolicy {

    /// First line of the README Go writes into every build cache (`GOCACHE`).
    public static let goBuildCacheReadmeFirstLine = "This directory holds cached build artifacts from the Go build system."

    /// Bytes read from a candidate README; Go's first line is well under this.
    static let goBuildCacheReadmeReadLimit = 256

    /// True when `url` is a Go build cache (Go's README) or module cache (`cache/download`), whatever its name.
    /// `trim.txt` is not required: Go writes it only on its first trim, and the README text is Go's alone.
    public static func isGoCacheLayout(_ url: URL) -> Bool {
        isGoBuildCacheLayout(url) || isGoModuleCacheLayout(url)
    }

    /// Lowercased children `isGoCacheLayout` looks for: a folder with neither is no Go cache, on any kind of volume.
    static let goCacheLayoutEntryNames: Set<String> = ["readme", "cache"]

    /// Parent levels `isInsideGoCacheLayout` inspects before giving up.
    static let goCacheAncestorLevelLimit = 32

    /// Levels below a folder `holdsGoCacheLayout` inspects (`.cache/go/build`).
    static let goCacheHolderDepth = 2

    /// Entries listed per folder by `holdsGoCacheLayout`, and directories kept from them.
    static let goCacheHolderEntryLimit = 256
    static let goCacheHolderDirectoryLimit = 64

    /// True when `url` is a Go cache or holds one within two levels (`.cache/go/build`); bounded listings only.
    public static func holdsGoCacheLayout(_ url: URL) -> Bool {
        isGoCacheLayout(url) || holdsGoCacheLayout(below: url, levels: goCacheHolderDepth)
    }

    /// True when an ancestor of `url`, below the home folder and the volume root, is a Go cache (`GOMODCACHE=$PWD/tmp/pkg/mod`).
    public static func isInsideGoCacheLayout(
        _ url: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        let home = homeDirectory.standardizedFileURL.path
        var current = url.standardizedFileURL
        for _ in 0..<goCacheAncestorLevelLimit {
            let parent = current.deletingLastPathComponent().standardizedFileURL
            guard parent.path != current.path, parent.path != "/", parent.path != home,
                  (try? parent.resourceValues(forKeys: [.isVolumeKey]))?.isVolume != true else { return false }
            if isGoCacheLayout(parent) { return true }
            current = parent
        }
        return false
    }

    private static func holdsGoCacheLayout(below url: URL, levels: Int) -> Bool {
        guard levels > 0 else { return false }
        return boundedChildDirectories(of: url).contains { child in
            isGoCacheLayout(child) || holdsGoCacheLayout(below: child, levels: levels - 1)
        }
    }

    /// Real child directories from a capped listing. A cap hit reads as "not a holder": the rule may offer
    /// the folder, but CleanupEngine's fail-closed pre-trash walk still refuses any Go cache inside it.
    private static func boundedChildDirectories(of url: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: keys, options: [.skipsSubdirectoryDescendants, .skipsPackageDescendants]
        ) else { return [] }
        var directories: [URL] = []
        var listed = 0
        while listed < goCacheHolderEntryLimit, directories.count < goCacheHolderDirectoryLimit,
              let child = enumerator.nextObject() as? URL {
            listed += 1
            let values = try? child.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true, values?.isSymbolicLink != true { directories.append(child) }
        }
        return directories
    }

    /// True for a `README` or `cache` entry whose folder is a Go cache, so the pre-trash walk finds nested ones.
    static func marksGoCacheLayout(_ entry: URL) -> Bool {
        switch entry.lastPathComponent {
        case "README": return isGoBuildCacheLayout(entry.deletingLastPathComponent())
        case "cache": return isGoModuleCacheLayout(entry.deletingLastPathComponent())
        default: return false
        }
    }

    static func isGoBuildCacheLayout(_ url: URL) -> Bool {
        let readme = url.appending(path: "README")
        // Regular files only: opening a FIFO named README would block the scan.
        guard (try? readme.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let handle = try? FileHandle(forReadingFrom: readme) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: goBuildCacheReadmeReadLimit) else { return false }
        let firstLine = String(decoding: head, as: UTF8.self).split(whereSeparator: \.isNewline).first ?? ""
        return firstLine.trimmingCharacters(in: .whitespaces) == goBuildCacheReadmeFirstLine
    }

    static func isGoModuleCacheLayout(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.appending(path: "cache/download").path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }
}
