import Foundation
import PareCore

// MARK: - The frozen Review of a clean

extension ScanDashboardViewModel {
    /// The selection exactly as a confirm would send it now; nil while labels are pending.
    func makeCleanReview() -> CleanReview? {
        guard let findings = findingsToClean(for: .selected) else { return nil }
        return CleanReview(
            findings: findings, permanentPaths: permanentPaths, holds: cleanHolds, rows: cleanRows,
            folderIdByPath: selection.folderIdByPath
        )
    }

    /// What the list holds back at this moment.
    var cleanHolds: CleanReview.Holds {
        let hot = cacheActivity.filter { $0.value.activity == .hot }
        return CleanReview.Holds(
            hot: Set(hot.keys), undated: Set(hot.filter { $0.value.newestEntryDate == nil }.keys),
            projectHeld: heldProjectPaths, onlyCopies: heldOnlyCopyPaths
        )
    }

    /// What `CleanReview.refreshed` compares with; `excludedSince` are the paths excluded after the freeze.
    func cleanReviewCurrent(for review: CleanReview, excludedSince: [String] = []) -> CleanReview.Current {
        let excluded = Set(Self.findings(review.findings, heldBy: excludedSince).map(\.path))
        let paths = review.findings.map(\.path)
        let safe = review.findings.filter { $0.riskLevel == .safe }.map(\.path)
        return CleanReview.Current(
            holds: cleanHolds,
            advanced: Set(paths.filter { findingsByPath[$0]?.riskLevel == .advanced }),
            needsReview: Set(safe.filter { findingsByPath[$0]?.riskLevel == .review }),
            excluded: excluded,
            missing: Set(paths.filter { findingsByPath[$0] == nil }).subtracting(excluded),
            sizes: Dictionary(
                paths.compactMap { path in
                    findingsByPath[path].map { (path, CleanReview.Size(bytes: $0.sizeBytes, isComplete: $0.isSizeComplete)) }
                },
                uniquingKeysWith: { first, _ in first }
            )
        )
    }

    /// A second try at what a clean kept, from these results; nil while they are outdated or their labels are pending.
    func makeRestReview(of kept: [CleanReview.Kept]) -> CleanReview? {
        guard state == .success, !areResultsOutdated, !isLabelingCacheActivity else { return nil }
        return CleanReview.rest(
            of: kept, in: findingsByPath, holds: cleanHolds, permanentPaths: permanentPaths, rows: cleanRows,
            folderIdByPath: selection.folderIdByPath
        )
    }
}
