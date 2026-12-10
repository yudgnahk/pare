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

    /// True when `url` is a Go cache or directly holds one (`.cache/go`); one listing, never a deep walk.
    public static func holdsGoCacheLayout(_ url: URL) -> Bool {
        if isGoCacheLayout(url) { return true }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys)) ?? []
        return children.contains { child in
            let values = try? child.resourceValues(forKeys: Set(keys))
            return values?.isDirectory == true && values?.isSymbolicLink != true && isGoCacheLayout(child)
        }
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
