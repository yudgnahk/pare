import Foundation

// MARK: - Cleanup-time persona allow-list

extension ScanPolicy {

    /// Persona markers `CleanupEngine` matches as path prefixes: `…/jetbrains/goland` must cover `GoLand2024.1`.
    /// `launchAgentPathMarkers` is deliberately absent: LaunchAgent plists are never cleanable.
    public static let cleanupPersonaPrefixMarkers: [String] = designerSafePathMarkers
        + designerReviewPathMarkers
        + videoBuilderSafePathMarkers
        + videoBuilderReviewPathMarkers
        + developerSafePathMarkers
        + developerReviewPathMarkers
        + developerDockerReviewPathMarkers
        + developerDockerSafePathMarkers
        + browserExtendedSafePathMarkers
        + browserExtendedReviewPathMarkers
        + browserReviewDataPathMarkers
        + mobileSyncBackupPathMarkers
        + productivitySafePathMarkers
        + productivityReviewPathMarkers

    /// Persona markers that must end on a whole component: `/library/pnpm` never covers `pnpm-old`.
    public static let cleanupPersonaComponentMarkers: [String] = developerPackageCacheMarkers + aiToolSafePathMarkers

    /// The persona half of `CleanupEngine`'s re-check: Docker VM disks never, Chromium profile caches only in a profile.
    public static func isCleanupPersonaPath(_ url: URL) -> Bool {
        if isDockerNeverDeletePath(url) { return false }
        return matchesPersonaPath(
            url,
            allowedMarkers: cleanupPersonaPrefixMarkers,
            componentMarkers: cleanupPersonaComponentMarkers,
            allowsChromiumProfileFolders: true
        )
    }
}
