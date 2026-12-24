import Foundation

// MARK: - Wrong-platform binaries and native trees (R1.7 split)

extension ScanPolicy {

    public static let windowsExecutableExtensions: Set<String> = ["exe", "msi", "dll"]
    public static let linuxExecutableExtensions: Set<String> = ["deb", "rpm", "appimage"]
    // Union — used for the CleanupEngine bypass guard.
    static let nonMacOSDownloadExtensions: Set<String> =
        windowsExecutableExtensions.union(linuxExecutableExtensions)

    /// Folder names of multi-platform native trees; source folders use them too, so callers need a macOS sibling
    /// unless the root holds only native trees (JetBrains plugins).
    public static let nonMacPlatformDirectoryNames: Set<String> = [
        "win", "win32", "win64", "windows",
        "linux", "linux-x86_64", "linux-aarch64", "linux-arm64",
        "linux-x86", "linux_x64", "linux_aarch64", "linux_arm64",
    ]

    /// Directory names that hold macOS natives in multi-platform trees.
    public static let macPlatformDirectoryNames: Set<String> = [
        "darwin", "macos", "osx", "mac",
        "darwin-x64", "darwin-arm64", "darwin_x64", "darwin_arm64",
        "macos-x64", "macos-arm64", "osx-x64", "osx-arm64",
        "mac-x64", "mac-arm64",
    ]

    /// Installed editor and IDE trees with natives for several platforms.
    /// Not npx, Yarn, pnpm or Bun: those caches are findings as a whole, so a folder inside would count twice.
    public static let wrongPlatformScanRootRelativePaths: [String] = [
        ".vscode/extensions",
        ".cursor/extensions",
        ".windsurf/extensions",
        "Library/Application Support/Code/CachedExtensionVSIXs",
        "Library/Application Support/Cursor/CachedExtensionVSIXs",
        "Library/Application Support/JetBrains",
    ]

    /// Compound platform-arch directory names such as `win32-x64` / `linux-arm64`.
    /// These almost never collide with source folders and are safe to flag alone.
    public static func isCompoundNonMacPlatformDirectoryName(_ name: String) -> Bool {
        let n = name.lowercased()
        if macPlatformDirectoryNames.contains(n) { return false }
        if isMacPlatformDirectoryName(n) { return false }
        let prefixes = ["win32-", "win64-", "windows-", "win32_", "win64_", "windows_", "linux-", "linux_"]
        return prefixes.contains { n.hasPrefix($0) && n.count > $0.count }
    }

    public static func isMacPlatformDirectoryName(_ name: String) -> Bool {
        let n = name.lowercased()
        if macPlatformDirectoryNames.contains(n) { return true }
        return n.hasPrefix("darwin-") || n.hasPrefix("darwin_")
            || n.hasPrefix("macos-") || n.hasPrefix("macos_")
            || n.hasPrefix("osx-") || n.hasPrefix("osx_")
            || n.hasPrefix("mac-") || n.hasPrefix("mac_")
    }

    public static func isNonMacPlatformDirectoryName(_ name: String) -> Bool {
        let n = name.lowercased()
        return nonMacPlatformDirectoryNames.contains(n) || isCompoundNonMacPlatformDirectoryName(n)
    }

    /// `true` when any path component is a non-macOS platform native directory name.
    /// Used to avoid double-counting file findings under whole-folder wrong-platform hits.
    public static func isUnderWrongPlatformNativeDirectory(_ url: URL) -> Bool {
        url.pathComponents.contains { isNonMacPlatformDirectoryName($0) }
    }

    /// True for a non-macOS binary directly in `~/Downloads`, never in a project's own `downloads/` folder.
    public static func isWrongPlatformBinary(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard nonMacOSDownloadExtensions.contains(ext) else { return false }
        let home = FileManager.default.homeDirectoryForCurrentUser.path.lowercased()
        let downloadsPrefix = home + "/downloads/"
        let path = url.path.lowercased()
        guard path.hasPrefix(downloadsPrefix) else { return false }
        // Top-level only — reject files inside subdirectories of ~/Downloads.
        return !path.dropFirst(downloadsPrefix.count).contains("/")
    }

    /// Scan-time check against double counting; cleanup must use the stricter `isCleanableWrongPlatformPath`.
    public static func isWrongPlatformPath(_ url: URL) -> Bool {
        isWrongPlatformBinary(url) || isUnderWrongPlatformNativeDirectory(url)
    }

    /// Cleanup gate: only files at the top of `~/Downloads` and native folders under the scanned editor roots pass.
    /// A bare `linux/` or `win32/` elsewhere (`~/Documents/linux/notes`) must not unlock cleanup.
    public static func isCleanableWrongPlatformPath(_ url: URL) -> Bool {
        if isWrongPlatformBinary(url) { return true }
        guard isUnderWrongPlatformNativeDirectory(url) else { return false }
        return wrongPlatformScanRootRelativePaths.contains { relative in
            let root = FileManager.default.homeDirectoryForCurrentUser.appending(path: relative)
            return isEqualToOrDescendant(candidate: url, root: root)
        }
    }
}
