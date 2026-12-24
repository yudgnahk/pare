import Foundation

/// App caches under ~/Library/Caches, one finding per top-level folder.
/// Browser and developer package caches are left to their own rules.
public struct UserCachesRule: ScanRule {
    public let id = "user-caches"
    public let title = "User Cache Folders"
    public let reason = "User app cache (safe to regenerate)"
    public let category: ScanCategory = .userCaches
    public let riskLevel: RiskLevel = .safe
    public let confidence: Double = 0.95

    private static let excludedTopLevelNames = ScanPolicy.userCachesExcludedTopLevelFolderNames

    public init() {}

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        let home = environment.homeDirectory
        var findings: [ScanFinding] = []

        let cachesRoot = home.appending(path: "Library/Caches")
        findings += scanTopLevelCacheFolders(in: cachesRoot, sizeIndex: environment.sizeIndex)

        // No mediaanalysisd or Library/Suggestions: deleting them makes Photos and Siri index everything again.
        let containerCaches: [String] = [
            "Library/Containers/com.apple.wallpaper.agent/Data/Library/Caches/com.apple.wallpaper.caches",
        ]
        for relative in containerCaches {
            findings += ScanFindingBuilder.directoryFindings(
                at: home.appending(path: relative),
                category: category,
                riskLevel: riskLevel,
                reason: "User app cache — reconstructible",
                confidence: confidence,
                sizeIndex: environment.sizeIndex
            )
        }

        return findings
    }

    private func scanTopLevelCacheFolders(in root: URL, sizeIndex: DirectorySizeIndex) -> [ScanFinding] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }

        guard let children = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var findings: [ScanFinding] = []
        for child in children {
            // Name checks run before the file branch so protected top-level files are skipped too.
            let name = child.lastPathComponent.lowercased()
            if Self.excludedTopLevelNames.contains(name) || ScanPolicy.isUserCacheFolderProtected(name: name) { continue }
            // The engine refuses these names (`com.apple.nsurlsessiond`), so offering them is a dead end.
            if ScanPolicy.containsSensitiveDataMarker(child) { continue }
            let res = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if res?.isSymbolicLink == true { continue }
            guard res?.isDirectory == true else {
                // Small top-level files (e.g. brew_cask_catalog.json) — include if non-trivial.
                let size = FileSystemUtils.fileSize(url: child)
                guard size >= 256 * 1024 else { continue }
                findings.append(ScanFinding(
                    category: category,
                    riskLevel: riskLevel,
                    reason: reason,
                    path: child.path,
                    sizeBytes: size,
                    lastUsed: (try? child.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                    confidence: confidence
                ))
                continue
            }

            let reviewContent = ScanPolicy.reviewRequiredUserCacheFolders[name]
            findings += ScanFindingBuilder.directoryFindings(
                at: child,
                category: category,
                riskLevel: reviewContent?.riskLevel ?? riskLevel,
                reason: reviewContent?.reason(folderName: child.lastPathComponent)
                    ?? "User app cache (\(child.lastPathComponent)) — reconstructible",
                confidence: confidence,
                sizeIndex: sizeIndex
            )
        }
        return findings
    }
}
