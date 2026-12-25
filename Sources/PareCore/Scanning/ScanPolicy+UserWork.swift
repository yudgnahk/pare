import Foundation

/// Something inside a rebuildable folder that no tool can bring back.
public enum UserWorkInFolder: Sendable, Equatable {
    /// `pip install -e git+…` (or `hg+`, `svn+`, `bzr+`) and Poetry's `develop = true` check out into the environment,
    /// and people edit there.
    case sourceCheckout
    /// `git worktree add build/wt`: no build tool makes one, and only its uncommitted files know what was in it.
    case linkedWorktree
    /// Jars from `mvn install`, `publishToMavenLocal` or `sbt publishM2`, which no repository can send again.
    case localMavenArtifacts

    public var reason: String {
        switch self {
        case .sourceCheckout: return "it holds a source checkout, which may have changes of yours"
        case .linkedWorktree: return "it holds a git worktree, which may have changes of yours"
        case .localMavenArtifacts: return "it holds artifacts with no record of a download, which may exist only on this Mac"
        }
    }
}

// MARK: - The user's own work inside a rebuildable folder

extension ScanPolicy {

    /// Checked for every entry of the walk before a folder is removed.
    static func userWork(at entry: URL, proof: FolderProof?) -> UserWorkInFolder? {
        let name = entry.lastPathComponent.lowercased()
        if proof == .projectDependency, sourceCheckoutMarkers.contains(name) { return .sourceCheckout }
        switch name {
        case ".git":
            // Clones stay allowed: SwiftPM and CMake check out their dependencies into the build folder.
            return GitCandidateChecks.isLinkedWorktreeFile(entry) ? .linkedWorktree : nil
        case localMavenMetadataName:
            return isInsideMavenRepository(entry) ? .localMavenArtifacts : nil
        default:
            return isUntrackedMavenVersion(entry) ? .localMavenArtifacts : nil
        }
    }

    /// Git, Mercurial, Subversion and Bazaar: every kind of checkout pip can make.
    private static let sourceCheckoutMarkers: Set<String> = [".git", ".hg", ".svn", ".bzr"]

    /// Maven and Gradle write it beside the versions of every locally installed artifact, never for a download.
    private static let localMavenMetadataName = "maven-metadata-local.xml"

    /// Maven 3 and later write one beside everything they download, Maven 3.0 under the second name.
    private static let mavenDownloadRecordNames: Set<String> = ["_remote.repositories", "_maven.repositories"]
    private static let mavenDescriptorExtension = "pom"

    /// `sbt publishM2` before 2.1 leaves no other sign than the missing download record. Maven 2 downloads look the same.
    private static func isUntrackedMavenVersion(_ descriptor: URL) -> Bool {
        guard descriptor.pathExtension.lowercased() == mavenDescriptorExtension, isInsideMavenRepository(descriptor) else {
            return false
        }
        let version = descriptor.deletingLastPathComponent()
        return !mavenDownloadRecordNames.contains {
            FileManager.default.fileExists(atPath: version.appending(path: $0).path)
        }
    }

    private static func isInsideMavenRepository(_ url: URL) -> Bool {
        let components = url.pathComponents.map { $0.lowercased() }
        return components.indices.dropFirst().contains { components[$0 - 1] == ".m2" && components[$0] == "repository" }
    }

    /// Limits of the scan's own look; the walk at cleanup decides whatever this one did not reach.
    public static let localMavenScanEntryBudget = 100_000
    public static let localMavenScanTimeBudget: TimeInterval = 3

    /// True once an artifact without a download record is seen; false when there is none within the limits.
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
            var hasDescriptor = false
            var hasDownloadRecord = false
            let listed = DirectoryListing.forEach(in: folder) { entry in
                visited += 1
                if entry.kind == .directory { subfolders.append(entry.name) }
                let name = entry.name.lowercased()
                hasDescriptor = hasDescriptor || name.hasSuffix("." + mavenDescriptorExtension)
                hasDownloadRecord = hasDownloadRecord || mavenDownloadRecordNames.contains(name)
                isFound = name == localMavenMetadataName
                return !isFound && visited < entryBudget
            }
            // A listing cut short by the budget proves nothing about a missing record.
            if visited < entryBudget, hasDescriptor, !hasDownloadRecord { isFound = true }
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
            let checkout = $0
            return sourceCheckoutMarkers.contains {
                FileManager.default.fileExists(atPath: checkout.appending(path: $0).path)
            }
        }
    }

    private static func subfolders(of folder: URL) -> [URL] {
        guard let listing = DirectoryListing.contents(of: folder) else { return [] }
        return listing.entries.filter { $0.kind == .directory }.map(listing.url(of:))
    }
}
