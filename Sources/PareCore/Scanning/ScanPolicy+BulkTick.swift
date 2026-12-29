import Foundation

// MARK: - Review items a category checkbox may tick

extension ScanPolicy {

    /// Listed one by one, so an item of a new Review rule needs its own tick until someone adds it here. Never anything that
    /// may hold the user's files, settings, a backup, installed tools or an only copy.
    public static func mayTickReviewInBulk(
        _ url: URL, category: ScanCategory, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        guard !holdsInstalledTools(url), xcodeOnlyCopyNote(forPath: url.path) == nil else { return false }
        switch category {
        // `dist` and `build` may hold release files that no reinstall brings back.
        case .projectArtifacts:
            return isProjectDependencyDirectory(url.lastPathComponent)
        case .browserCaches:
            return isRebuildableBrowserCache(url, home: home)
        case .userCaches:
            return isDownloadedAgainCache(url, home: home)
        case .developerPackageCaches:
            return isPnpmStoreVersionPath(url)
        case .developerSimulatorCaches, .designerCaches, .videoBuilderCaches:
            guard let relative = lowercasedComponents(of: url, below: home) else { return false }
            return renderedAgainFolders.contains { relative.starts(with: $0) }
        case .temporaryFiles, .logsAndCrashReports, .developerBuildArtifacts, .aiToolCaches, .installerFiles,
             .applications, .deviceBackups, .productivityCaches, .launchAgents, .diagnostics:
            return false
        }
    }

    /// Lowercased, below the home folder. Final Cut Pro's backups are left out on purpose.
    private static let renderedAgainFolders: [[String]] = [
        ["library", "developer", "coresimulator", "caches"],
        ["library", "application support", "adobe", "common", "peak files"],
        ["movies", "adobe premiere pro video previews"],
        ["movies", "adobe after effects disk cache"],
        ["movies", "final cut pro render files"],
        ["movies", "davinci resolve", "cacheclip"],
    ]

    /// Test browsers and downloaded models; installed packages and saved data in the same list need their own tick.
    private static func isDownloadedAgainCache(_ url: URL, home: URL) -> Bool {
        guard let relative = lowercasedComponents(of: url, below: home),
              relative.count >= 3, relative.starts(with: ["library", "caches"]) else { return false }
        switch reviewRequiredUserCacheFolders[relative[2]] {
        case .testBrowsers, .downloadedModels: return true
        case .installedPackages, .savedData, .localHistory, .signedInProfiles, nil: return false
        }
    }
}
