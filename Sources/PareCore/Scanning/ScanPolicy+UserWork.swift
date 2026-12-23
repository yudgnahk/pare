import Foundation

/// Something inside a rebuildable folder that no tool can bring back.
public enum UserWorkInFolder: Sendable, Equatable {
    /// `pip install -e git+…` and Poetry's `develop = true` clone into the environment, and people edit there.
    case gitRepository
    /// `git worktree add build/wt`: no build tool makes one, and only its uncommitted files know what was in it.
    case linkedWorktree
    /// Jars from `mvn install` or `publishToMavenLocal`, which no repository can send again.
    case localMavenArtifacts

    public var reason: String {
        switch self {
        case .gitRepository: return "it holds a git repository, which may have changes of yours"
        case .linkedWorktree: return "it holds a git worktree, which may have changes of yours"
        case .localMavenArtifacts: return "it holds artifacts installed on this Mac, which can't be downloaded again"
        }
    }
}

// MARK: - The user's own work inside a rebuildable folder

extension ScanPolicy {

    /// Checked for every entry of the walk before a folder is removed.
    static func userWork(at entry: URL, proof: FolderProof?) -> UserWorkInFolder? {
        switch entry.lastPathComponent.lowercased() {
        case ".git":
            if proof == .projectDependency { return .gitRepository }
            // Clones stay allowed: SwiftPM and CMake check out their dependencies into the build folder.
            return GitCandidateChecks.isLinkedWorktreeFile(entry) ? .linkedWorktree : nil
        case localMavenMetadataName:
            return isInsideMavenRepository(entry) ? .localMavenArtifacts : nil
        default:
            return nil
        }
    }

    /// Maven and Gradle write it beside the versions of every locally installed artifact, never for a download.
    private static let localMavenMetadataName = "maven-metadata-local.xml"

    private static func isInsideMavenRepository(_ url: URL) -> Bool {
        let components = url.pathComponents.map { $0.lowercased() }
        return components.indices.dropFirst().contains { components[$0 - 1] == ".m2" && components[$0] == "repository" }
    }

    /// Limits of the scan's own look; the walk at cleanup decides whatever this one did not reach.
    public static let localMavenScanEntryBudget = 100_000
    public static let localMavenScanTimeBudget: TimeInterval = 3

    /// True once a locally installed artifact is seen; false when there is none within the limits.
    public static func holdsLocalMavenArtifacts(
        _ repository: URL,
        entryBudget: Int = localMavenScanEntryBudget,
        timeBudget: TimeInterval = localMavenScanTimeBudget
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeBudget)
        var pending = [repository]
        var visited = 0
        var isFound = false
        while !isFound, visited < entryBudget, Date() < deadline, !Task.isCancelled, let folder = pending.popLast() {
            var subfolders: [String] = []
            let listed = DirectoryListing.forEach(in: folder) { entry in
                visited += 1
                if entry.kind == .directory { subfolders.append(entry.name) }
                isFound = entry.name.lowercased() == localMavenMetadataName
                return !isFound && visited < entryBudget
            }
            if let listed { pending += subfolders.map { listed.appendingPathComponent($0, isDirectory: true) } }
        }
        return isFound
    }

    /// Folders listed per dependency folder while looking for clones.
    static let dependencyCheckoutListingBudget = 200

    /// Where pip and Poetry (`src/<name>`) and Bundler (`ruby/<version>/bundler/gems/<name>`) put their clones. A few
    /// listings, for the scan; a clone anywhere else is found by the walk at cleanup.
    public static func holdsKnownDependencyCheckout(_ dependency: URL) -> Bool {
        let parents: [URL]
        switch dependency.lastPathComponent.lowercased() {
        case "venv", ".venv":
            parents = [dependency.appending(path: "src")]
        case ".bundle":
            parents = subfolders(of: dependency.appending(path: "ruby")).map { $0.appending(path: "bundler/gems") }
        default:
            return false
        }
        return parents.flatMap(subfolders(of:)).prefix(dependencyCheckoutListingBudget).contains {
            FileManager.default.fileExists(atPath: $0.appending(path: ".git").path)
        }
    }

    private static func subfolders(of folder: URL) -> [URL] {
        guard let listing = DirectoryListing.contents(of: folder) else { return [] }
        return listing.entries.filter { $0.kind == .directory }.map(listing.url(of:))
    }
}
