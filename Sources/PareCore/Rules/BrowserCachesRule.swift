import Foundation

/// Reports each browser disk cache folder (one per profile and cache type) as one item, so a clean is one move, not
/// one per cached file. Locations live in `ScanPolicy.browserStores`.
public struct BrowserCachesRule: ScanRule {
    public let id = "browser-caches"
    public let title = "Browser Caches"
    public let reason = "Browser disk cache"
    public let category: ScanCategory = .browserCaches
    public let riskLevel: RiskLevel = .review
    public let confidence: Double = 0.88
    public let startsEarly = true

    public init() {}

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScanResult(environment: ScanEnvironment) async throws -> ScanRuleResult? {
        var findings: [ScanFinding] = []
        var unreadable: [String] = []
        for store in ScanPolicy.browserStores {
            guard let cacheRoot = store.cacheRoot else { continue }
            let root = environment.homeDirectory.appending(path: cacheRoot)
            guard FileManager.default.fileExists(atPath: root.path) else { continue }
            let listing = Self.cacheFolders(of: store, root: root)
            if !listing.isComplete { unreadable.append(store.name) }
            findings += listing.folders
                .filter { Self.isOfferable($0, home: environment.homeDirectory) }
                .flatMap { self.findings(for: $0, store: store, root: root, sizeIndex: environment.sizeIndex) }
        }
        return ScanRuleResult(
            findings: findings,
            incompleteMessage: unreadable.isEmpty
                ? nil : "Couldn't read the cache folders of \(unreadable.joined(separator: ", "))."
        )
    }

    // MARK: - Private

    /// `isComplete` is false when a folder that should hold caches could not be listed.
    private struct Listing {
        var folders: [URL] = []
        var isComplete = true

        static func + (lhs: Listing, rhs: Listing) -> Listing {
            Listing(folders: lhs.folders + rhs.folders, isComplete: lhs.isComplete && rhs.isComplete)
        }
    }

    private static func cacheFolders(of store: BrowserStore, root: URL) -> Listing {
        switch store.layout {
        case .single:
            return Listing(folders: [root], isComplete: subfolders(of: root).isComplete)
        case .firefox:
            let profiles = root.appending(path: "Profiles")
            guard FileManager.default.fileExists(atPath: profiles.path) else { return Listing() }
            return subfolders(ofEach: subfolders(of: profiles))
        case .chromium:
            let children = subfolders(of: root)
            let isProfile = { (url: URL) in ScanPolicy.isChromiumProfileName(url.lastPathComponent) }
            let profiles = Listing(folders: children.folders.filter(isProfile), isComplete: children.isComplete)
            return Listing(folders: children.folders.filter { !isProfile($0) }) + subfolders(ofEach: profiles)
        }
    }

    private static func subfolders(ofEach parents: Listing) -> Listing {
        parents.folders.map(subfolders).reduce(Listing(isComplete: parents.isComplete), +)
    }

    /// Real folders only, sorted by name.
    private static func subfolders(of folder: URL) -> Listing {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
            return Listing(isComplete: false)
        }
        return Listing(folders: names.sorted().map { folder.appending(path: $0) }.filter { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        })
    }

    /// The same location, name and symlink checks `CleanupEngine` makes, so no row is offered that it always refuses.
    private static func isOfferable(_ folder: URL, home: URL) -> Bool {
        ScanPolicy.isBrowserDiskCache(folder, home: home) && ScanPolicy.isLowImpactPath(folder)
            && !ScanPolicy.hasSymbolicLinkComponent(atPath: folder.path)
    }

    private func findings(
        for folder: URL, store: BrowserStore, root: URL, sizeIndex: DirectorySizeIndex
    ) -> [ScanFinding] {
        ScanFindingBuilder.directoryFindings(
            at: folder,
            category: category,
            riskLevel: riskLevel,
            reason: Self.reason(for: folder, store: store, root: root),
            confidence: confidence,
            sizeIndex: sizeIndex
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
