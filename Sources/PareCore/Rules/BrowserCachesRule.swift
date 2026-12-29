import Foundation

/// Reports each browser disk cache folder (one per profile and cache type) as one item, so a clean is one move, not
/// one per cached file. Locations live in `ScanPolicy.browserStores`, the `.safe` ones in `isSafeChromiumDiskCache`.
public struct BrowserCachesRule: ScanRule {
    public let id = "browser-caches"
    public let title = "Browser Caches"
    public let reason = "Browser disk cache"
    public let category: ScanCategory = .browserCaches
    public let riskLevel: RiskLevel = .review  // the default; a finding is `.safe` only where `ScanPolicy` says so
    public let confidence: Double = 0.88
    public let startsEarly = true

    private let list: KnownFolderAccess.Lister

    /// `list` is injected so tests can deny a folder without touching permissions.
    public init(list: @escaping KnownFolderAccess.Lister = KnownFolderAccess.fileSystemLister) {
        self.list = list
    }

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScanResult(environment: ScanEnvironment) async throws -> ScanRuleResult? {
        var findings: [ScanFinding] = []
        var unreadable: [String] = []
        var denied: Set<String> = []
        for store in ScanPolicy.browserStores {
            guard let cacheRoot = store.cacheRoot else { continue }
            let root = environment.homeDirectory.appending(path: cacheRoot)
            guard FileManager.default.fileExists(atPath: root.path) else {
                // macOS can hide a protected folder from `fileExists`; only listing tells.
                denied.formUnion(KnownFolderAccess.deniedPaths(among: [root], list: list))
                continue
            }
            let listing = Self.cacheFolders(of: store, root: root, list: list)
            if !listing.isComplete { unreadable.append(store.name) }
            denied.formUnion(listing.denied)
            findings += listing.folders
                .filter { Self.isOfferable($0, home: environment.homeDirectory) }
                .flatMap { self.findings(for: $0, store: store, root: root, environment: environment) }
        }
        return ScanRuleResult(
            findings: findings,
            incompleteMessage: unreadable.isEmpty
                ? nil : "Couldn't read the cache folders of \(unreadable.joined(separator: ", ")).",
            unreadablePaths: denied
        )
    }

    // MARK: - Private

    /// `isComplete` is false when a folder that should hold caches could not be listed for another reason than access.
    private struct Listing {
        var folders: [URL] = []
        var isComplete = true
        /// Folders macOS refused to list.
        var denied: Set<String> = []

        static func + (lhs: Listing, rhs: Listing) -> Listing {
            Listing(
                folders: lhs.folders + rhs.folders, isComplete: lhs.isComplete && rhs.isComplete,
                denied: lhs.denied.union(rhs.denied)
            )
        }
    }

    private static func cacheFolders(of store: BrowserStore, root: URL, list: KnownFolderAccess.Lister) -> Listing {
        switch store.layout {
        case .single:
            let children = subfolders(of: root, list: list)
            return Listing(folders: [root], isComplete: children.isComplete, denied: children.denied)
        case .firefox:
            let profiles = root.appending(path: "Profiles")
            guard FileManager.default.fileExists(atPath: profiles.path) else { return Listing() }
            return subfolders(ofEach: subfolders(of: profiles, list: list), list: list)
        case .chromium:
            let children = subfolders(of: root, list: list)
            let isProfile = { (url: URL) in ScanPolicy.isChromiumProfileName(url.lastPathComponent) }
            let profiles = Listing(
                folders: children.folders.filter(isProfile), isComplete: children.isComplete, denied: children.denied
            )
            return Listing(folders: children.folders.filter { !isProfile($0) }) + subfolders(ofEach: profiles, list: list)
        }
    }

    private static func subfolders(ofEach parents: Listing, list: KnownFolderAccess.Lister) -> Listing {
        parents.folders.map { subfolders(of: $0, list: list) }
            .reduce(Listing(isComplete: parents.isComplete, denied: parents.denied), +)
    }

    /// Real folders only, sorted by name.
    private static func subfolders(of folder: URL, list: KnownFolderAccess.Lister) -> Listing {
        switch KnownFolderAccess.probe(folder, list: list) {
        case .readable(let names):
            return Listing(folders: names.sorted().map { folder.appending(path: $0) }.filter { url in
                (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            })
        case .denied:
            return Listing(denied: [folder.path])
        case .absent, .failed:
            return Listing(isComplete: false)
        }
    }

    /// The same location, name and symlink checks `CleanupEngine` makes, so no row is offered that it always refuses.
    private static func isOfferable(_ folder: URL, home: URL) -> Bool {
        ScanPolicy.isBrowserDiskCache(folder, home: home) && ScanPolicy.isLowImpactPath(folder)
            && !ScanPolicy.hasSymbolicLinkComponent(atPath: folder.path)
    }

    private func findings(
        for folder: URL, store: BrowserStore, root: URL, environment: ScanEnvironment
    ) -> [ScanFinding] {
        ScanFindingBuilder.directoryFindings(
            at: folder,
            category: category,
            riskLevel: ScanPolicy.isSafeChromiumDiskCache(folder, home: environment.homeDirectory) ? .safe : riskLevel,
            reason: Self.reason(for: folder, store: store, root: root),
            confidence: confidence,
            sizeIndex: environment.sizeIndex
        )
    }

    /// `Chrome Profile 1: Code Cache`; Firefox and Safari have no profile name worth showing.
    private static func reason(for folder: URL, store: BrowserStore, root: URL) -> String {
        guard store.layout != .single else { return "\(store.name) disk cache" }
        let parent = folder.deletingLastPathComponent()
        let hasProfile = store.layout == .chromium && parent.lastPathComponent != root.lastPathComponent
        return store.name + (hasProfile ? " \(parent.lastPathComponent)" : "") + ": \(folder.lastPathComponent)"
    }
}
