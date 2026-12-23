import Foundation

// MARK: - Poetry's cache folder

extension ScanPolicy {

    /// Lowercased children of `Library/Caches/pypoetry` that hold only downloads.
    public static let poetryDownloadFolderNames: [String] = ["cache", "artifacts"]

    /// True for Poetry's cache folder as a whole and everything in it but the downloads: `virtualenvs` holds live environments.
    static func isProtectedPoetryPath(components: [String]) -> Bool {
        components.indices.dropFirst(2).contains { index in
            guard components[index - 2] == "library", components[index - 1] == "caches",
                  components[index] == "pypoetry" else { return false }
            let child = components.dropFirst(index + 1).first
            return !poetryDownloadFolderNames.contains(child ?? "")
        }
    }
}
