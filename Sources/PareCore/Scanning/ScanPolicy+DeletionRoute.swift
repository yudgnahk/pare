import Foundation

/// How a cleaned item leaves the disk.
public enum DeletionRoute: String, Codable, Sendable {
    /// Recoverable until the Trash is emptied.
    case trash
    /// Gone at once, with no undo.
    case permanent
}

// MARK: - Deletion route

extension ScanPolicy {

    /// Home-relative caches whose owner rebuilds or downloads them again. Listed one by one, never derived from the
    /// broader allow-lists: those also admit unknown apps' caches, logs, snapshots and settings folders.
    public static let permanentlyDeletableCachePaths: [String] = sourceNamedCachePaths + [
        // VS Code
        "Library/Caches/com.microsoft.VSCode.ShipIt",
        "Library/Application Support/Code/CachedExtensionVSIXs",
        // AI tools
        "Library/Application Support/Cursor/Cache",
        "Library/Application Support/Cursor/CachedData",
        "Library/Application Support/Cursor/Code Cache",
        "Library/Application Support/Claude/Cache",
        "Library/Application Support/Claude/CachedData",
        "Library/Application Support/Claude/Code Cache",
        "Library/Application Support/Windsurf/Cache",
        "Library/Application Support/Windsurf/CachedData",
        "Library/Application Support/Windsurf/Code Cache",
        "Library/Caches/com.github.copilot-for-xcode",
        ".continue/cache",
        ".cache/opencode",
    ]

    /// Categories of the rules that report those caches; a path match under any other category is Trash.
    public static let permanentlyDeletableCategories: Set<ScanCategory> = [
        .developerPackageCaches, .developerBuildArtifacts, .aiToolCaches, .browserCaches,
    ]

    private static let permanentlyDeletableComponents: [[String]] = permanentlyDeletableCachePaths.map {
        $0.lowercased().split(separator: "/").map(String.init)
    }

    /// `.permanent` only for a `.safe` finding, or one only regrowth moved out of `.safe`, inside a known rebuildable cache under `home`; everything else,
    /// temporary files included, is `.trash`.
    public static func deletionRoute(
        for finding: ScanFinding,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> DeletionRoute {
        guard isSafeOrRegrownSafe(finding), permanentlyDeletableCategories.contains(finding.category) else { return .trash }
        let url = URL(fileURLWithPath: finding.path)
        guard let relative = lowercasedComponents(of: url, below: home),
              isPermanentlyDeletableCache(url, relativeComponents: relative),
              !relative.contains(where: isNonMacPlatformDirectoryName),
              !requiresReview(url), !isNeverCleanPath(url), !isSearchIndexSensitivePath(url) else { return .trash }
        return .permanent
    }

    /// True when any of `mountPoints` is at or inside `url`: a recursive delete must never reach another volume.
    public static func holdsMountPoint(_ url: URL, mountPoints: [String]) -> Bool {
        mountPoints.contains { isCanonicallyEqualToOrDescendant(candidate: URL(fileURLWithPath: $0), root: url) }
    }

    private static func isSafeOrRegrownSafe(_ finding: ScanFinding) -> Bool {
        switch finding.riskLevel {
        case .safe: return true
        case .advanced: return false
        case .review:
            return finding.annotations.contains { annotation in
                if case .regrew(_, originalRisk: .safe) = annotation { return true }
                return false
            }
        }
    }

    private static func isPermanentlyDeletableCache(_ url: URL, relativeComponents: [String]) -> Bool {
        if permanentlyDeletableComponents.contains(where: { relativeComponents.starts(with: $0) }) { return true }
        return relativeComponents.starts(with: ["library", "application support"]) && isChromiumProfileFolderPath(url)
    }

    /// Nil when `url` is not strictly inside `home`.
    static func lowercasedComponents(of url: URL, below home: URL) -> [String]? {
        let components = canonicalPathURL(url).pathComponents.map { $0.lowercased() }
        let homeComponents = canonicalPathURL(home).pathComponents.map { $0.lowercased() }
        guard components.count > homeComponents.count, components.starts(with: homeComponents) else { return nil }
        return Array(components.dropFirst(homeComponents.count))
    }
}
