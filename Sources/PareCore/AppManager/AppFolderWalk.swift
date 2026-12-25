import Foundation

/// Finds app bundles in an applications folder and in the folders suites make inside it.
enum AppFolderWalk {
    /// `/Applications/Suite/Tools/App.app` is the deepest layout installers use.
    static let maxDepth = 3
    static let maxFolders = 1_000

    /// Never enters a bundle or a linked folder.
    static func appBundles(in root: URL) -> [URL] {
        var found: [URL] = []
        var folders = [root]
        var visited = 0
        for _ in 0..<maxDepth {
            var next: [URL] = []
            for folder in folders where visited < maxFolders {
                visited += 1
                for entry in entries(of: folder) {
                    if entry.pathExtension.lowercased() == "app" {
                        found.append(entry)
                    } else if isPlainFolder(entry) {
                        next.append(entry)
                    }
                }
            }
            folders = next
        }
        return found
    }

    /// Drops links to an app that has its own row; other links stay, so the user can see where the app really is.
    static func withoutLinksToListedApps(_ paths: [String]) -> Set<String> {
        let real = Set(paths.filter { !ScanPolicy.isSymbolicLink(atPath: $0) }.map(ScanPolicy.physicalAppPath))
        return Set(paths.filter { path in
            ScanPolicy.linkedAppBundle(forRow: path).map { !real.contains($0) } ?? true
        })
    }

    private static func entries(of folder: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().filter { !$0.hasPrefix(".") }.map { folder.appendingPathComponent($0) }
    }

    private static func isPlainFolder(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isPackage == false && values?.isSymbolicLink == false
    }
}
