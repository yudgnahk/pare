import Foundation

// MARK: - Age thresholds and gates (R1.7 split)

extension ScanPolicy {

    public static let defaultCacheMinAgeSeconds: TimeInterval = 3 * 24 * 60 * 60

    /// No age gate for download caches: they are rebuilt on demand.
    public static let reconstructibleCacheMinAgeSeconds: TimeInterval = 0

    // MARK: Named per-rule age thresholds (R1.5)
    // Single source of truth — rules must reference these, never inline literals.

    /// Older sibling backup of a device that has a newer backup.
    public static let deviceBackupStaleAgeSeconds: TimeInterval = 30 * 24 * 60 * 60
    /// The ONLY backup of a device — flag much later (180 days).
    public static let deviceBackupSingleStaleAgeSeconds: TimeInterval = 180 * 24 * 60 * 60
    /// Orphaned LaunchAgent plists — don't flag recently installed agents.
    public static let launchAgentOrphanMinAgeSeconds: TimeInterval = 30 * 24 * 60 * 60
    /// Website data and autofill (`BrowserReviewDataRule`).
    public static let browserReviewDataMinAgeSeconds: TimeInterval = 30 * 24 * 60 * 60
    /// Superseded JetBrains IDE version data.
    public static let jetBrainsStaleVersionMinAgeSeconds: TimeInterval = 90 * 24 * 60 * 60
    /// Installer files — give users time to install before flagging.
    public static let installerFileMinAgeSeconds: TimeInterval = 7 * 24 * 60 * 60

    /// Age gate for cleanup re-checks. Reconstructible package caches use a short
    /// floor and rebuildable browser caches under `home` none; other categories keep their default.
    public static func minimumAgeSeconds(
        forCleanupPath url: URL,
        category: ScanCategory,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> TimeInterval? {
        if category == .browserCaches, isRebuildableBrowserCache(url, home: home) { return nil }
        if containsAnyMarker(url.path.lowercased(), reconstructibleToolCacheMarkers, wholeComponents: true) {
            return reconstructibleCacheMinAgeSeconds
        }
        return defaultMinimumAgeSeconds(for: category)
    }

    /// Reconstructible markers minus the catch-all `/library/caches/`, which keeps its category gate.
    private static let reconstructibleToolCacheMarkers = reconstructibleCachePathMarkers.filter { $0 != "/library/caches/" }

    /// True when the URL was last modified (or, without an mtime, created) at least `minimumAgeSeconds` ago.
    /// Fails closed: an unreadable date never counts as old enough.
    public static func passesUnusedAge(for url: URL, minimumAgeSeconds: TimeInterval, now: Date = Date()) -> Bool {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .creationDateKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return false }
        guard let lastUsed = values.contentModificationDate ?? values.creationDate else { return false }
        return now.timeIntervalSince(lastUsed) >= minimumAgeSeconds
    }

    public static func defaultMinimumAgeSeconds(for category: ScanCategory) -> TimeInterval? {
        switch category {
        case .userCaches, .temporaryFiles, .browserCaches, .developerPackageCaches,
             .developerSimulatorCaches, .designerCaches, .videoBuilderCaches, .aiToolCaches:
            return defaultCacheMinAgeSeconds  // 3 days
        case .logsAndCrashReports:
            return 24 * 60 * 60  // 1 day
        case .installerFiles:
            return installerFileMinAgeSeconds
        case .developerBuildArtifacts, .applications:
            return nil
        case .projectArtifacts:
            return 7 * 24 * 60 * 60  // 7 days — avoid flagging freshly created build dirs
        case .deviceBackups:
            return deviceBackupStaleAgeSeconds
        case .productivityCaches:
            return defaultCacheMinAgeSeconds  // 3 days
        case .launchAgents:
            return launchAgentOrphanMinAgeSeconds
        case .diagnostics:
            return nil
        }
    }

    /// The date used for age checks: a file's mtime, or a folder's older of creation and modification.
    /// An app migration resets a folder's mtime and a restored backup its creation date, so the older one is real.
    public static func effectiveAgeDate(from values: URLResourceValues) -> Date? {
        guard values.isDirectory == true else { return values.contentModificationDate }
        let candidates = [values.creationDate, values.contentModificationDate].compactMap { $0 }
        return candidates.min()
    }

    /// Age date of a project artifact, or nil (gates fail closed) when any date is unreadable.
    /// Hidden caches also count their children's mtimes, because builds rewrite files inside (`.build/build.db`).
    public static func projectArtifactAgeDate(for url: URL, values: URLResourceValues) -> Date? {
        guard let own = effectiveAgeDate(from: values) else { return nil }
        guard projectArtifactRequiredSiblingMarkers[url.lastPathComponent.lowercased()] != nil else { return own }
        let key: URLResourceKey = .contentModificationDateKey
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [key]
        ) else { return nil }
        var newest = own
        for child in children {
            guard let date = try? child.resourceValues(forKeys: [key]).contentModificationDate else { return nil }
            newest = max(newest, date)
        }
        return newest
    }

    /// Fails closed: when an age gate applies, an unknown age never passes it.
    public static func passesMinimumAge(for resourceValues: URLResourceValues, minimumAgeSeconds: TimeInterval?, now: Date = Date()) -> Bool {
        guard let minimumAgeSeconds else { return true }
        guard let date = effectiveAgeDate(from: resourceValues) else { return false }
        return now.timeIntervalSince(date) >= minimumAgeSeconds
    }
}
