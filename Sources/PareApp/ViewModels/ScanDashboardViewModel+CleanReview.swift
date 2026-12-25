import Foundation
import PareCore

// MARK: - The frozen Review of a clean

extension ScanDashboardViewModel {
    /// The selection exactly as a confirm would send it now; nil while labels are pending.
    func makeCleanReview() -> CleanReview? {
        guard let findings = findingsToClean(for: .selected) else { return nil }
        return CleanReview(
            findings: findings, permanentPaths: permanentPaths, reportOnly: reportOnlyHolders, holds: cleanHolds,
            rows: cleanRows, folderIdByPath: selection.folderIdByPath
        )
    }

    /// What the list holds back at this moment.
    var cleanHolds: CleanReview.Holds {
        let hot = cacheActivity.filter { $0.value.activity == .hot }
        return CleanReview.Holds(
            hot: Set(hot.keys), undated: Set(hot.filter { $0.value.newestEntryDate == nil }.keys),
            projectHeld: heldProjectPaths, projectUnchecked: uncheckedProjectPaths, onlyCopies: heldOnlyCopyPaths
        )
    }

    /// What `CleanReview.refreshed` compares with; `excludedSince` are the paths excluded after the freeze.
    func cleanReviewCurrent(for review: CleanReview, excludedSince: [String] = []) -> CleanReview.Current {
        let excluded = Set(Self.findings(review.findings, heldBy: excludedSince).map(\.path))
        return review.current(in: findingsByPath, holds: cleanHolds, excluded: excluded)
    }

    /// A second try at what a clean kept, from these results; nil while they are outdated or their labels are pending.
    func makeRestReview(of kept: [CleanReview.Kept]) -> CleanReview? {
        guard state == .success, !areResultsOutdated, !isLabelingCacheActivity else { return nil }
        return CleanReview.rest(
            of: kept, in: findingsByPath, reportOnly: reportOnlyHolders, holds: cleanHolds,
            permanentPaths: permanentPaths, rows: cleanRows, folderIdByPath: selection.folderIdByPath
        )
    }
}
