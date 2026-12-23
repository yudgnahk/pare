import Foundation

// MARK: - Temporary locations

extension ScanPolicy {

    /// System scratch roots (canonical spelling): anything below them is low impact.
    public static let systemTemporaryRootPaths = ["/private/tmp", "/private/var/tmp"]

    /// Per-user temp/cache root (`$TMPDIR` lives here); only its `tmp`/`temp`/`TemporaryItems` folders count.
    public static let perUserTemporaryRootPath = "/private/var/folders"

    /// Lowercased folder names that mark scratch space inside `perUserTemporaryRootPath`.
    public static let temporaryFolderNames: Set<String> = ["tmp", "temp", "temporaryitems"]

    /// True below a system scratch root, or inside a scratch folder under the per-user root;
    /// a project's own `tmp/` or a `~/Documents/temp` is never temporary.
    public static func isTemporaryLocation(_ url: URL) -> Bool {
        let path = canonicalPathKey(url.path)
        if systemTemporaryRootPaths.contains(where: { path.hasPrefix($0 + "/") }) { return true }
        guard path.hasPrefix(perUserTemporaryRootPath + "/") else { return false }
        return path.split(separator: "/").dropLast().contains { temporaryFolderNames.contains(String($0)) }
    }
}
