import Foundation
import Darwin

extension ScanPolicy {

    /// macOS roots that are symlinks into `/private`; Foundation reports both spellings.
    private static let privateAliasRoots = ["/tmp", "/var", "/etc"]

    /// Standardized path with `/tmp`, `/var` and `/etc` under `/private`, without reading the disk.
    /// Also maps `/System/Volumes/Data/<root>` to `/<root>`, except in the Disk Analyzer, whose breadcrumbs need it.
    public static func canonicalPathURL(_ url: URL, normalizingFirmlinks: Bool = true) -> URL {
        var path = url.standardizedFileURL.path
        if normalizingFirmlinks {
            path = firmlinkNormalizedPath(path)
        }
        for alias in privateAliasRoots where path == alias || path.hasPrefix(alias + "/") {
            return URL(fileURLWithPath: "/private" + path)
        }
        return URL(fileURLWithPath: path)
    }

    /// The absolute path in an environment value, standardized; nil for `/`, one-level paths and home, which hold far
    /// more than one tool's data. `acceptsAnyFolder` takes everything but `/` and keeps the path as written.
    static func declaredPath(_ value: String?, home: URL, acceptsAnyFolder: Bool = false) -> URL? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              trimmed.hasPrefix("/"), trimmed.count > 1 else { return nil }
        let url = URL(fileURLWithPath: trimmed)
        guard !acceptsAnyFolder else { return url }
        let standardized = url.standardizedFileURL
        guard standardized.pathComponents.count > 2, standardized.path != home.standardizedFileURL.path else { return nil }
        return standardized
    }

    /// One lookup key for every spelling of a path: canonical (`/var` → `/private/var`) and lowercased.
    public static func canonicalPathKey(_ path: String) -> String {
        canonicalPathURL(URL(fileURLWithPath: path)).path.lowercased()
    }

    /// String-only component containment for per-file hot paths: no URL allocation, no case folding,
    /// trailing slashes ignored, so `…/com.spotify.client` covers `…/com.spotify.client/x` but not `….client.helper`.
    public static func isEqualToOrDescendant(path: String, rootPath: String) -> Bool {
        let candidate = withoutTrailingSlashes(path.utf8)
        let root = withoutTrailingSlashes(rootPath.utf8)
        guard candidate.starts(with: root) else { return false }
        let rest = candidate.dropFirst(root.count)
        return rest.isEmpty || rest.first == pathSeparatorByte
    }

    private static let pathSeparatorByte = UInt8(ascii: "/")

    private static func withoutTrailingSlashes(_ bytes: String.UTF8View) -> Substring.UTF8View {
        var end = bytes.endIndex
        while end > bytes.startIndex, bytes[bytes.index(before: end)] == pathSeparatorByte {
            end = bytes.index(before: end)
        }
        return bytes[bytes.startIndex..<end]
    }

    /// Mount point of the writable Data volume that firmlinks point into.
    public static let dataVolumeRoot = "/System/Volumes/Data"

    /// Used when `/usr/share/firmlinks` is unreadable; each maps `/System/Volumes/Data/<name>` to `/<name>`.
    static let fallbackFirmlinkRoots = [
        "Users", "Applications", "Library", "private", "usr/local", "opt", "cores", "Volumes",
        "AppleInternal", "pkg", "System/Library/Caches",
    ]

    /// (data-volume spelling, root spelling) pairs, longest first so nested firmlinks win.
    static let firmlinkPairs: [(data: String, root: String)] = firmlinkPairs(
        fromFile: (try? String(contentsOfFile: "/usr/share/firmlinks", encoding: .utf8)) ?? ""
    )

    /// Parses `/usr/share/firmlinks` lines (`/<root>\t<data-relative>`), falling back to the static list.
    static func firmlinkPairs(fromFile contents: String) -> [(data: String, root: String)] {
        let parsed: [(data: String, root: String)] = contents.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: true).map(String.init)
            guard fields.count == 2, fields[0].hasPrefix("/"), !fields[1].isEmpty, !fields[1].hasPrefix("/") else {
                return nil
            }
            return (data: dataVolumeRoot + "/" + fields[1], root: fields[0])
        }
        let pairs = parsed.isEmpty
            ? fallbackFirmlinkRoots.map { (data: dataVolumeRoot + "/" + $0, root: "/" + $0) }
            : parsed
        return pairs.sorted { $0.data.count > $1.data.count }
    }

    /// Rewrites a `/System/Volumes/Data/<firmlink>` prefix to `/<firmlink>` on whole components only.
    static func firmlinkNormalizedPath(_ path: String, pairs: [(data: String, root: String)] = firmlinkPairs) -> String {
        guard path.hasPrefix(dataVolumeRoot + "/") else { return path }
        for pair in pairs {
            if path == pair.data { return pair.root }
            if path.hasPrefix(pair.data + "/") { return pair.root + path.dropFirst(pair.data.count) }
        }
        return path
    }

    /// `isEqualToOrDescendant` after `canonicalPathURL` on both sides, so `/var/…` matches `/private/var/…`.
    public static func isCanonicallyEqualToOrDescendant(
        candidate: URL,
        root: URL,
        caseSensitive: Bool = false
    ) -> Bool {
        // Never standardized again: Foundation drops `/private` only from paths that exist, so the two could differ.
        let fold: (String) -> String = caseSensitive ? { $0 } : { $0.lowercased() }
        return isEqualToOrDescendant(
            candidateComponents: canonicalPathURL(candidate).pathComponents.map(fold),
            rootComponents: canonicalPathURL(root).pathComponents.map(fold)
        )
    }

    /// Whether the volume holding `path` (or its nearest existing ancestor) distinguishes name case.
    /// Unknown answers count as case-sensitive: stricter matching can only drop matches, never add them.
    public static func volumeSupportsCaseSensitiveNames(atPath path: String) -> Bool {
        var url = URL(fileURLWithPath: path).standardizedFileURL
        while true {
            if let values = try? url.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]),
               let caseSensitive = values.volumeSupportsCaseSensitiveNames {
                return caseSensitive
            }
            let parent = url.deletingLastPathComponent()
            guard parent.path != url.path else { return true }
            url = parent
        }
    }

    /// False when `path` holds a `.` or `..` component, which a gate and the file system can resolve differently.
    public static func hasNoRelativeComponent(_ path: String) -> Bool {
        !path.split(separator: "/").contains { $0 == "." || $0 == ".." }
    }

    /// macOS-owned `/private` alias roots — exempt so every temp or `/var/folders` path is not blocked.
    private static let symlinkExemptSystemPaths: Set<String> = Set(["/private", "/private/tmp"] + privateAliasRoots)

    /// True when any component of `path` (after standardizing) is a symbolic link, ignoring the system aliases.
    public static func hasSymbolicLinkComponent(atPath path: String) -> Bool {
        var current = ""
        for component in URL(fileURLWithPath: path).standardizedFileURL.pathComponents {
            current = current.isEmpty
                ? component
                : URL(fileURLWithPath: current).appendingPathComponent(component).path
            if symlinkExemptSystemPaths.contains(current) { continue }
            if isSymbolicLink(atPath: current) { return true }
        }
        return false
    }

    static func isSymbolicLink(atPath path: String) -> Bool {
        var metadata = stat()
        return lstat(path, &metadata) == 0 && (metadata.st_mode & S_IFMT) == S_IFLNK
    }
}
