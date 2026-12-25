import Foundation

/// Where a cache-root candidate was discovered. Recorded on every resolved root
/// so findings can explain *why* a directory was considered (and tests can assert it).
public enum CacheRootSource: String, Sendable {
    /// Foundation's `.cachesDirectory` for the user domain (normally `~/Library/Caches`).
    case platform
    /// XDG Base Directory root — `XDG_CACHE_HOME` when absolute, else `~/.cache`.
    case xdg
    /// A tool-specific environment variable (e.g. `UV_CACHE_DIR`).
    case environment
    /// Output of a tool-native discovery command (e.g. `uv cache dir`).
    case tool

    /// Short human-readable label for finding reasons.
    public var label: String {
        switch self {
        case .platform: return "macOS cache root"
        case .xdg: return "XDG"
        case .environment: return "environment"
        case .tool: return "tool CLI"
        }
    }
}

/// A validated, canonicalized cache root plus its discovery source.
public struct ResolvedCacheRoot: Sendable, Equatable {
    public let url: URL
    public let source: CacheRootSource

    public init(url: URL, source: CacheRootSource) {
        self.url = url
        self.source = source
    }
}

/// Finds the cache roots to check for a tool.
/// A resolved root only produces findings; it never allows cleanup by itself.
public struct CacheRootResolver: Sendable {
    /// Maximum accepted length for a tool-reported path (defensive bound).
    static let maxToolReportedPathLength = 1024

    /// Injected platform cache root. Production default: Foundation `.cachesDirectory`.
    /// Tests inject a fake root (or nil) so the real `~/Library/Caches` is never used.
    public let platformCacheRoot: URL?

    /// Injected environment. Production default: the process environment.
    public let environmentVariables: [String: String]

    public init(
        platformCacheRoot: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
        environmentVariables: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.platformCacheRoot = platformCacheRoot
        self.environmentVariables = environmentVariables
    }

    // MARK: - Root resolution

    /// Platform + XDG cache roots for the given home directory, canonicalized,
    /// validated against dangerous roots, and deduplicated (first source wins).
    public func resolveBaseRoots(homeDirectory: URL) -> [ResolvedCacheRoot] {
        var candidates: [ResolvedCacheRoot] = []
        if let platformCacheRoot {
            candidates.append(ResolvedCacheRoot(url: platformCacheRoot, source: .platform))
        }
        candidates.append(ResolvedCacheRoot(url: xdgCacheRoot(homeDirectory: homeDirectory), source: .xdg))

        var seen = Set<String>()
        var resolved: [ResolvedCacheRoot] = []
        for candidate in candidates {
            let canonical = Self.canonicalURL(candidate.url)
            guard !Self.isDangerousRoot(canonical, homeDirectory: homeDirectory) else { continue }
            guard seen.insert(canonical.path.lowercased()).inserted else { continue }
            resolved.append(ResolvedCacheRoot(url: canonical, source: candidate.source))
        }
        return resolved
    }

    /// `XDG_CACHE_HOME`, or `<home>/.cache` when it is unset, relative (as the spec requires) or dangerous.
    public func xdgCacheRoot(homeDirectory: URL) -> URL {
        let fallback = homeDirectory.appending(path: ".cache")
        // `isDangerousRoot` judges the resolved folder, so a short path that links elsewhere stays usable.
        guard let declared = ScanPolicy.declaredPath(
            environmentVariables["XDG_CACHE_HOME"], home: homeDirectory, acceptsAnyFolder: true
        ) else { return fallback }

        let url = Self.canonicalURL(declared)
        guard !Self.isDangerousRoot(url, homeDirectory: homeDirectory) else { return fallback }
        return url
    }

    // MARK: - Validation helpers

    /// A canonical URL from a tool's or variable's path text, or nil when it is malformed or dangerous.
    public static func validatedToolReportedPath(_ raw: String, homeDirectory: URL) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= maxToolReportedPathLength,
              trimmed.hasPrefix("/"),
              !trimmed.contains("\n"),
              !trimmed.contains("\r"),
              !trimmed.contains("\0")
        else { return nil }

        let url = canonicalURL(URL(fileURLWithPath: trimmed))
        guard !isDangerousRoot(url, homeDirectory: homeDirectory) else { return nil }
        return url
    }

    /// Standardizes the path and resolves symlinks if it exists, so two spellings of one folder match.
    public static func canonicalURL(_ url: URL) -> URL {
        let standardized = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: standardized.path) else { return standardized }
        return standardized.resolvingSymlinksInPath()
    }

    /// True for roots that must never count as cache storage: `/` and its children, system folders, home, ~/Library.
    /// Both spellings are checked, so macOS's `/var → /private/var` link cannot hide one.
    public static func isDangerousRoot(_ url: URL, homeDirectory: URL) -> Bool {
        let standardized = url.standardizedFileURL
        // "/" has 1 path component; a direct child of "/" has 2 — both are dangerous roots.
        guard standardized.pathComponents.count > 2 else { return true }

        let candidatePaths = comparablePaths(for: standardized)
        let dangerousExactPaths: Set<String> = [
            "/private/tmp",
            "/private/var",
            "/private/etc",
            "/var/tmp",
            "/system/library",
            "/library/caches",
        ]
        if !candidatePaths.isDisjoint(with: dangerousExactPaths) { return true }

        let homePaths = comparablePaths(for: homeDirectory.standardizedFileURL)
        if !candidatePaths.isDisjoint(with: homePaths) { return true }
        let homeLibraryPaths = Set(homePaths.map { $0 + "/library" })
        if !candidatePaths.isDisjoint(with: homeLibraryPaths) { return true }
        return false
    }

    /// Lowercased standardized + symlink-resolved spellings of a path, for
    /// equality comparisons that must survive `/var → /private/var` style links.
    private static func comparablePaths(for url: URL) -> Set<String> {
        Set([
            url.path.lowercased(),
            url.resolvingSymlinksInPath().path.lowercased(),
        ])
    }
}
