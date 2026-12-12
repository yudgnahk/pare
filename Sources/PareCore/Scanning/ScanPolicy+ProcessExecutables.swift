import Foundation

extension ScanPolicy {
    /// Roots whose executables are macOS itself; Pare never offers to quit them.
    static let systemExecutableRoots = ["/system", "/usr/libexec", "/usr/sbin", "/sbin", "/library/apple"]

    /// True for executables under a macOS system root, by whole path component after canonicalising.
    public static func isSystemExecutablePath(_ path: String) -> Bool {
        let key = canonicalPathKey(path)
        return systemExecutableRoots.contains { key == $0 || key.hasPrefix($0 + "/") }
    }
}
