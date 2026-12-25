import Foundation

// MARK: - Never-clean working sets

extension ScanPolicy {

    /// Lowercased path-component runs of tool-managed caches that must never reach the Trash,
    /// matched anywhere in a path so the check does not depend on the home directory.
    public static let neverCleanComponentSequences: [[String]] = [
        ["library", "caches", "go-build"],
        ["go", "pkg", "mod"],
        // A project-local or XDG-style `GOCACHE` that `go env` may not report.
        [".cache", "go-build"],
    ]

    /// Lowercased `Library/Caches` folders that hold live state, not cache.
    public static let neverCleanUserCacheFolderNames: Set<String> = [
        // Google identity state; deleting it makes Google apps rewrite it at ~50 MB/s.
        "gippseudonymousid", "cctclearcutlogger", e5BundleCacheFolderName,
        // macOS daemons: HomeKit homes, app containers, iCloud sync (`cloudd`, `bird`).
        "com.apple.homekit", "com.apple.homed", "com.apple.containermanagerd", "cloudkit", "com.apple.bird",
    ]

    /// Lowercased component runs of app user data (sessions, credentials, identity, iCloud sync state).
    /// Trashing anything under iCloud Drive deletes it on every device; CloudDocs is the sync daemon's database.
    public static let neverCleanUserDataComponentSequences: [[String]] = [
        [".local", "share", "opencode", "storage"],
        [".local", "share", "opencode", "auth.json"],
        ["library", "application support", "clouddocs"],
        ["library", "mobile documents"],
        // VM disks: trashing one under a VM corrupts it, so only the owning tool removes them.
        [".lima"],
        [".colima"],
        [".config", "colima"],
        [".minikube", "machines"],
        [".local", "share", "containers", "podman", "machine"],
        [".android", "avd"],
        ["library", "containers", "com.utmapp.utm", "data", "documents"],
        ["documents", "virtual machines.localized"],
        ["documents", "virtual machines"],
    ] + neverCleanAIDataComponentSequences + neverCleanUserCacheFolderNames.sorted().map { ["library", "caches", $0] }

    /// File-name prefixes protected directly inside a parent run, so SQLite `-wal`/`-shm` side files match too.
    public static let neverCleanUserDataFilePrefixes: [(parent: [String], prefix: String)] = [
        (parent: [".local", "share", "opencode"], prefix: "opencode.db"),
    ]

    /// True for Go's build and module caches (default spelling or a `go env` location) and for protected user data.
    public static func isNeverCleanPath(
        _ url: URL,
        customRoots: [URL] = GoCacheLocations.shared.resolvedRoots,
        aiDataRoots: [URL] = processAIDataRoots
    ) -> Bool {
        let components = url.standardizedFileURL.pathComponents.map { $0.lowercased() }
        let matchesDefault = neverCleanComponentSequences.contains { containsRun($0, in: components) }
        return matchesDefault
            || isProtectedUserDataPath(components: components)
            || aiDataRoots.contains { isCanonicallyEqualToOrDescendant(candidate: url, root: $0) }
            || customRoots.contains { isCanonicallyEqualToOrDescendant(candidate: url, root: $0) }
    }

    /// True when trashing `url` would take a never-clean location under `home` (or a custom Go cache) with it.
    public static func holdsNeverCleanLocation(
        _ url: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        customRoots: [URL] = GoCacheLocations.shared.resolvedRoots,
        aiDataRoots: [URL] = processAIDataRoots
    ) -> Bool {
        let runs = neverCleanComponentSequences + neverCleanUserDataComponentSequences
            + neverCleanUserDataFilePrefixes.map(\.parent) + [dockerVMDiskComponents]
        let locations = runs.map { $0.reduce(home) { $0.appending(path: $1) } } + customRoots + aiDataRoots
        return locations.contains { isCanonicallyEqualToOrDescendant(candidate: $0, root: url) }
    }

    /// True when `url` directly holds a `go-build` folder, so trashing it would take a Go build cache with it.
    public static func holdsGoBuildCache(
        _ url: URL,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Bool {
        fileExists(url.appending(path: "go-build").path)
    }

    /// True when `url` is a `go-build` folder in a never-clean spelling, at any depth below a folder being trashed.
    public static func isGoBuildCacheRoot(_ url: URL) -> Bool {
        url.lastPathComponent.lowercased() == "go-build" && isNeverCleanPath(url, customRoots: [], aiDataRoots: [])
    }

    /// Docker Desktop's VM disk folder under home, as matched by `isDockerNeverDeletePath`.
    static let dockerVMDiskComponents = ["library", "containers", "com.docker.docker", "data", "vms"]

    /// VM disk folders under home whose owner app's uninstall must leave them for the user.
    static let vmDiskComponentSequences: [[String]] = [
        dockerVMDiskComponents,
        ["library", "containers", "com.utmapp.utm", "data", "documents"],
    ]

    /// True when `url` is, sits in or holds Docker's VM disks, UTM's documents or a VM bundle.
    public static func isOrHoldsVMDisk(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        if isDockerNeverDeletePath(url) || url.standardizedFileURL.pathComponents.map({ $0.lowercased() })
            .contains(where: isVMBundleComponent) {
            return true
        }
        return vmDiskComponentSequences.map { $0.reduce(home) { $0.appending(path: $1) } }.contains {
            isCanonicallyEqualToOrDescendant(candidate: url, root: $0)
                || isCanonicallyEqualToOrDescendant(candidate: $0, root: url)
        }
    }

    /// Outcome of looking for a VM bundle inside a folder.
    public enum VMBundleScan: Sendable, Equatable {
        case found, clear, unknown
    }

    /// Entry budget for `scanForVMBundle`; a bigger tree is `.unknown`.
    public static let vmBundleWalkMaxEntries = 20_000

    /// Whether a VM bundle sits anywhere under directory `url`; `.unknown` when the walk errs or exceeds `maxEntries`.
    public static func scanForVMBundle(at url: URL, maxEntries: Int = vmBundleWalkMaxEntries) -> VMBundleScan {
        var failed = false
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [],
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in failed = true; return false }
        ) else { return .unknown }
        var seen = 0
        for case let entry as URL in enumerator {
            if isVMBundleComponent(entry.lastPathComponent.lowercased()) { return .found }
            seen += 1
            if seen > maxEntries { return .unknown }
        }
        return failed ? .unknown : .clear
    }

    /// The non-Go subset of `isNeverCleanPath`: app user data or identity state, never a cache.
    public static func isProtectedUserDataPath(_ url: URL, aiDataRoots: [URL] = processAIDataRoots) -> Bool {
        isProtectedUserDataPath(components: url.standardizedFileURL.pathComponents.map { $0.lowercased() })
            || aiDataRoots.contains { isCanonicallyEqualToOrDescendant(candidate: url, root: $0) }
    }

    /// VM bundle extensions protected wherever they sit: trashing one file inside breaks the VM.
    static let neverCleanVMBundleExtensions = [".pvm", ".utm", ".vmwarevm"]
    private static let reverseDNSRoots: Set<String> = ["com", "org", "net", "io", "app", "dev", "co", "me"]

    /// A VM bundle name, not a bundle ID such as UTM's own `com.utmapp.utm` container and cache folders.
    static func isVMBundleComponent(_ component: String) -> Bool {
        guard neverCleanVMBundleExtensions.contains(where: { component.hasSuffix($0) }) else { return false }
        let labels = component.split(separator: ".")
        let isBundleID = labels.count >= 3 && !component.contains(" ") && reverseDNSRoots.contains(String(labels[0]))
        return !isBundleID
    }

    private static func isProtectedUserDataPath(components: [String]) -> Bool {
        neverCleanUserDataComponentSequences.contains { containsRun($0, in: components) }
            || components.contains(where: isVMBundleComponent)
            || isProtectedPoetryPath(components: components)
            || neverCleanUserDataFilePrefixes.contains { entry in
                components.indices.contains { index in
                    index >= entry.parent.count
                        && components[index].hasPrefix(entry.prefix)
                        && components[(index - entry.parent.count)..<index].elementsEqual(entry.parent)
                }
            }
    }

    static func containsRun(_ run: [String], in components: [String]) -> Bool {
        guard !run.isEmpty, components.count >= run.count else { return false }
        return (0...(components.count - run.count)).contains { start in
            components[start..<(start + run.count)].elementsEqual(run)
        }
    }
}
