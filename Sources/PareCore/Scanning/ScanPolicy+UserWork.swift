import Foundation

/// Something inside a rebuildable folder that no tool can bring back.
public enum UserWorkInFolder: Sendable, Equatable {
    /// `pip install -e git+…` and Poetry's `develop = true` clone into the environment, and people edit there.
    case gitRepository

    public var reason: String {
        switch self {
        case .gitRepository: return "it holds a git repository, which may have changes of yours"
        }
    }
}

// MARK: - The user's own work inside a rebuildable folder

extension ScanPolicy {

    /// Checked for every entry of the walk before a folder is removed.
    static func userWork(at entry: URL, proof: FolderProof?) -> UserWorkInFolder? {
        guard entry.lastPathComponent.lowercased() == ".git" else { return nil }
        return proof == .projectDependency ? .gitRepository : nil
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
