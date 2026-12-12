import Foundation

// MARK: - Path safety predicates (R1.7 split — data lives in +Markers)

extension ScanPolicy {

    public static func isSearchIndexSensitivePath(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        return containsAnyMarker(path, searchIndexSensitivePathMarkers)
    }

    /// Large cleans cause heavy incremental Spotlight work (FSEvents), even without
    /// touching search-index caches. Thresholds for a user-facing heads-up.
    public static let largeCleanSpotlightWarningItemThreshold = 100
    public static let largeCleanSpotlightWarningBytesThreshold: Int64 = 1 * 1024 * 1024 * 1024 // 1 GB

    public static func shouldWarnAboutSpotlightIndexing(itemCount: Int, totalBytes: Int64) -> Bool {
        itemCount >= largeCleanSpotlightWarningItemThreshold
            || totalBytes >= largeCleanSpotlightWarningBytesThreshold
    }

    public static func isReconstructibleCachePath(_ url: URL) -> Bool {
        if isNeverCleanPath(url) || isSearchIndexSensitivePath(url) { return false }
        let path = url.path.lowercased()
        return containsAnyMarker(path, reconstructibleCachePathMarkers, wholeComponents: true)
    }

    /// True when the path contains a credential/user-data marker (bookmarks, history,
    /// login, session, cookies, keychain). Rules must use this — never a private,
    /// divergent copy of the marker list (R1.4).
    public static func containsSensitiveDataMarker(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        return containsAnyMarker(path, sensitiveDataMarkers)
    }

    /// True when the path matches an app-state-sensitive marker (settings, SSH keys, etc.).
    public static func containsAppStateSensitiveMarker(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        return containsAnyMarker(path, appStateSensitiveMarkers, orSuffix: true)
    }

    /// Entry/time budgets for the pre-trash walk under a directory finding.
    public static let directorySensitiveWalkEntryBudget = 10_000
    public static let directorySensitiveWalkTimeBudget: TimeInterval = 2.0

    /// Outcome of a bounded descendant check for sensitive / app-state markers.
    public enum DirectorySensitiveContent: Sendable, Equatable {
        /// No marker found within budget.
        case clear
        /// A descendant path matched a sensitive or app-state marker.
        case found
        /// Entry or time budget ran out before the tree was fully checked — treat as unsafe.
        case budgetExhausted
    }

    /// Walks `root` (no symlink following) looking for sensitive/app-state markers or a Go cache on any entry.
    /// Fail-closed: an unreadable enumerator or an exhausted budget returns `.budgetExhausted`.
    public static func directorySensitiveContent(
        under root: URL,
        entryBudget: Int = directorySensitiveWalkEntryBudget,
        timeBudget: TimeInterval = directorySensitiveWalkTimeBudget,
        now: () -> Date = Date.init
    ) -> DirectorySensitiveContent {
        let keys: [URLResourceKey] = [.isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else {
            return .budgetExhausted
        }

        var visited = 0
        let deadline = now().addingTimeInterval(timeBudget)
        while let entry = enumerator.nextObject() as? URL {
            visited += 1
            if visited > entryBudget || now() >= deadline {
                return .budgetExhausted
            }
            if containsSensitiveDataMarker(entry) || containsAppStateSensitiveMarker(entry)
                || isGoBuildCacheRoot(entry) || marksGoCacheLayout(entry)
                || isVMBundleComponent(entry.lastPathComponent.lowercased()) {
                return .found
            }
            let isLink = (try? entry.resourceValues(forKeys: Set(keys)))?.isSymbolicLink == true
            if isLink {
                enumerator.skipDescendants()
            }
        }
        return .clear
    }

    /// True when the path is JetBrains plugin/driver data requiring review.
    public static func isJetBrainsReviewRequiredPath(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        return jetBrainsReviewRequiredMarkerPairs.contains {
            path.contains($0.ide) && path.contains($0.subtree)
        }
    }

    /// Returns `true` for installer files sitting inside `~/Downloads` or `~/Desktop`. ZIP files
    /// are included so that installer ZIPs found by `InstallerFileRule` (which performs binary
    /// verification at scan time) can be cleaned by `CleanupEngine` after user confirmation.
    public static func isInstallerFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard installerExtensions.contains(ext) || ext == "zip" else { return false }
        let path = url.path.lowercased()
        let home = FileManager.default.homeDirectoryForCurrentUser.path.lowercased()
        return path.hasPrefix(home + "/downloads/")
            || path.hasPrefix(home + "/desktop/")
    }

    /// True for a top-level `Library/Caches` entry `UserCachesRule` must skip, folder or file.
    public static func isUserCacheFolderProtected(name: String) -> Bool {
        let lower = name.lowercased()
        return neverCleanUserCacheFolderNames.contains(lower)
            || userCacheProtectedFolderPrefixes.contains { lower.hasPrefix($0) }
    }

    /// `true` when the directory name is a dependency tree that must never be reclaimable.
    public static func isProjectDependencyDirectory(_ name: String) -> Bool {
        projectDependencyDirectoryNames.contains(name.lowercased())
    }

    /// Returns `true` when the URL's last path component is a known build-artifact directory name.
    /// NOTE: name-only match — for cleanup decisions use `isReclaimableProjectArtifact`,
    /// which additionally requires project-root evidence (fail-closed).
    public static func isProjectArtifact(_ url: URL) -> Bool {
        projectArtifactDirectoryNames.contains(url.lastPathComponent.lowercased())
    }

    public static func requiresGitIgnoreEvidence(_ url: URL) -> Bool {
        projectArtifactNamesRequiringGitIgnoreEvidence.contains(url.lastPathComponent.lowercased())
    }

    /// Ungated names always pass; gated names need git to report them ignored and untracked (nil fails closed).
    public static func gitEvidenceAllows(artifact url: URL, status: GitArtifactStatus?) -> Bool {
        guard requiresGitIgnoreEvidence(url) else { return true }
        return status == .ignoredUntracked
    }

    /// True when the artifact has no sibling-marker requirement, or one of its markers sits beside it.
    public static func hasRequiredSiblingMarker(
        _ url: URL,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Bool {
        guard let markers = projectArtifactRequiredSiblingMarkers[url.lastPathComponent.lowercased()] else { return true }
        let parent = url.deletingLastPathComponent().path
        return markers.contains { fileExists(parent + "/" + $0) }
    }

    /// Cleanup-time gate for project build artifacts. Fail-closed: a bare directory
    /// named `build`/`dist`/`target` anywhere on disk is NOT enough — the path must be
    /// under a registered project scan root, or an ancestor directory must contain a
    /// project marker (`.git`, `package.json`, `Cargo.toml`, …).
    /// The user's home directory itself is never accepted as project-root evidence
    /// (dotfile repos must not turn all of `~` into a cleanable project).
    public static func isReclaimableProjectArtifact(
        _ url: URL,
        registeredRootPaths: [String],
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Bool {
        guard isProjectArtifact(url) else { return false }
        // Before the registered-root shortcut: a root does not prove `.build` belongs to a Swift package.
        guard hasRequiredSiblingMarker(url, fileExists: fileExists),
              !holdsGoBuildCache(url, fileExists: fileExists), !holdsGoCacheLayout(url),
              !isInsideGoCacheLayout(url, homeDirectory: homeDirectory) else { return false }

        // Component matching: `/tmp` roots meet `/private/tmp` paths, and case folds only where the volume does.
        let caseSensitive = !registeredRootPaths.isEmpty && volumeSupportsCaseSensitiveNames(atPath: url.path)
        let underRegisteredRoot = registeredRootPaths.contains { root in
            !root.isEmpty && isCanonicallyEqualToOrDescendant(
                candidate: url, root: URL(fileURLWithPath: root), caseSensitive: caseSensitive
            )
        }
        if underRegisteredRoot { return true }

        let homePath = homeDirectory.path
        var ancestor = url.deletingLastPathComponent()
        for _ in 0..<projectRootEvidenceMaxAncestors {
            let ancestorPath = ancestor.path
            if ancestorPath == "/" || ancestorPath.isEmpty || ancestorPath == homePath { break }
            for marker in projectRootMarkerFileNames where fileExists(ancestorPath + "/" + marker) {
                return true
            }
            let parent = ancestor.deletingLastPathComponent()
            if parent.path == ancestorPath { break }
            ancestor = parent
        }
        return false
    }

    /// True when the path is home or above it, sits inside an app/framework bundle or a home SDK folder, or contains
    /// any `projectDiscoveryExcludedPathComponents` run as whole, case-sensitive components.
    public static func isExcludedFromProjectDiscovery(
        _ url: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        let components = url.standardizedFileURL.pathComponents
        if isHomeOrAncestor(url, home: home) { return true }
        if components.contains(where: isBundleComponent) { return true }
        if projectDiscoveryExcludedHomeFolders.contains(where: {
            isEqualToOrDescendant(candidate: url, root: home.appending(path: $0))
        }) { return true }
        return projectDiscoveryExcludedComponentRuns.contains { run in
            guard components.count >= run.count else { return false }
            return (0...(components.count - run.count)).contains { start in
                components[start..<(start + run.count)].elementsEqual(run)
            }
        }
    }

    /// A stray `~/package.json` must not make the whole home folder (and `~/Library`) one project to walk.
    public static func isHomeOrAncestor(_ url: URL, home: URL) -> Bool {
        let candidate = url.standardizedFileURL.pathComponents
        let homeComponents = home.standardizedFileURL.pathComponents
        return candidate.count <= homeComponents.count && homeComponents.starts(with: candidate)
    }

    /// True for a directory name like `Foo.app` or `Electron Framework.framework`.
    public static func isBundleComponent(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return !ext.isEmpty && projectDiscoveryExcludedBundleExtensions.contains(ext)
    }

    private static let projectDiscoveryExcludedComponentRuns: [[String]] =
        projectDiscoveryExcludedPathComponents.map { $0.split(separator: "/").map(String.init) }

    /// `allowedMarkers` match as substrings (prefixes), `componentMarkers` only as whole components; with
    /// `allowsChromiumProfileFolders`, a Chromium cache folder inside a known browser profile is allowed too.
    public static func matchesPersonaPath(
        _ url: URL,
        allowedMarkers: [String],
        componentMarkers: [String] = [],
        allowsChromiumProfileFolders: Bool = false
    ) -> Bool {
        // Tool-managed working sets beat every allow-marker below.
        if isNeverCleanPath(url) { return false }
        // Parity with isLowImpactPath (R1.6): search-index stores must never pass
        // the persona gate either — deleting them forces a costly reindex.
        if isSearchIndexSensitivePath(url) { return false }

        let path = url.path.lowercased()
        let isChromiumProfileFolder = isChromiumProfileFolderPath(url)

        if containsAnyMarker(path, protectedPathMarkers) {
            let allowsProtectedPath = isChromiumProfileFolder || containsAnyMarker(path, personaProtectedPathOverrides)
            guard allowsProtectedPath else {
                return false
            }
        }

        guard !containsAnyMarker(path, sensitiveDataMarkers),
              !containsAnyMarker(path, appStateSensitiveMarkers, orSuffix: true) else {
            return false
        }

        return containsAnyMarker(path, allowedMarkers)
            || containsAnyMarker(path, componentMarkers, wholeComponents: true)
            || (allowsChromiumProfileFolders && isChromiumProfileFolder)
    }

    public static func isLowImpactPath(_ url: URL) -> Bool {
        // Tool-managed working sets beat every allow-marker below (`/library/caches/` included).
        if isNeverCleanPath(url) { return false }
        // Spotlight / Help / media-analysis indexes are never "low impact" to delete.
        if isSearchIndexSensitivePath(url) { return false }

        let path = url.path.lowercased()

        let isProtected = containsAnyMarker(path, protectedPathMarkers)
        guard !isProtected else {
            return false
        }

        let containsSensitiveDataMarker = containsAnyMarker(path, sensitiveDataMarkers)
        guard !containsSensitiveDataMarker else {
            return false
        }

        let containsAppStateSensitiveMarker = containsAnyMarker(path, appStateSensitiveMarkers, orSuffix: true)
        guard !containsAppStateSensitiveMarker else {
            return false
        }

        return containsAnyMarker(path, lowImpactMarkers, wholeComponents: true) || isTemporaryLocation(url)
    }

    /// Returns `true` for apps inside /System/Applications — SIP-protected and cannot be removed.
    public static func isSystemApp(_ url: URL) -> Bool {
        url.path.hasPrefix("/System/")
    }

    /// Returns `true` for paths inside ~/Library/Group Containers.
    /// These are shared across app suites and must never be auto-selected for deletion.
    public static func isGroupContainer(_ url: URL) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path.lowercased()
        return url.path.lowercased().hasPrefix("\(home)/library/group containers/")
    }

    /// Exact path-component containment: `true` when `candidate` equals `root` or
    /// is a descendant of it. Comparison is component-wise (case-insensitive, like
    /// the other policy checks), so a root of `…/.cache/uv` matches
    /// `…/.cache/uv/archive-v0` but never `…/.cache/uvicorn` or `…/.cache/uv-backup`.
    /// New cache policies must use this instead of substring `path.contains` matching.
    public static func isEqualToOrDescendant(candidate: URL, root: URL) -> Bool {
        isEqualToOrDescendant(candidate: candidate, root: root, caseSensitive: false)
    }

    /// Component containment that honours the volume's case sensitivity when `caseSensitive` is true.
    public static func isEqualToOrDescendant(candidate: URL, root: URL, caseSensitive: Bool) -> Bool {
        let fold: (String) -> String = caseSensitive ? { $0 } : { $0.lowercased() }
        return isEqualToOrDescendant(
            candidateComponents: candidate.standardizedFileURL.pathComponents.map(fold),
            rootComponents: root.standardizedFileURL.pathComponents.map(fold)
        )
    }

    /// The same test over standardized, already case-folded components, for callers comparing many pairs.
    static func isEqualToOrDescendant(candidateComponents: [String], rootComponents: [String]) -> Bool {
        guard !rootComponents.isEmpty, candidateComponents.count >= rootComponents.count else { return false }
        return candidateComponents.starts(with: rootComponents)
    }
}
