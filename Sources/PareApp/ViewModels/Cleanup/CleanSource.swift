import Foundation
import PareCore

/// Whose clean a flow runs, and how its Review is made and looked at again.
@MainActor
struct CleanSource {
    let owner: CleanOwner
    /// Nil when no Review may open now.
    let makeReview: () -> CleanReview?
    /// The Review without what changed for the worse; the paths were excluded after it opened.
    let lookAgain: (CleanReview, [String]) -> CleanReview
    /// A second try at what a clean kept; nil when the source offers none.
    var makeRestReview: (([CleanReview.Kept]) -> CleanReview?)? = nil
    /// A Review of scan rows can't be confirmed once the scan's results are gone.
    var closesWithoutResults = false
    /// Said instead of the scan's label while a scan keeps the start waiting.
    var scanWaitNote: String? = nil

    /// The rows ticked on the Smart Scan list.
    static func selection(of scan: ScanDashboardViewModel) -> CleanSource {
        CleanSource(
            owner: .selected,
            makeReview: {
                guard scan.selectedCandidatesCount > 0, scan.state == .success, !scan.isLabelingCacheActivity
                else { return nil }
                return scan.makeCleanReview()
            },
            lookAgain: { review, excludedSince in
                review.refreshed(scan.cleanReviewCurrent(for: review, excludedSince: excludedSince))
            },
            makeRestReview: { scan.makeRestReview(of: $0) },
            closesWithoutResults: true
        )
    }

    /// The Disk Analyzer's tray; its findings are the user's own picks, so a hold known at the freeze takes nothing out.
    static func tray(of disk: DiskAnalyzerViewModel, scan: ScanDashboardViewModel, router: CleanupRouter) -> CleanSource {
        CleanSource(
            owner: .diskReview,
            makeReview: {
                guard disk.reviewTrayCount > 0, !disk.isSmartScanRunning, scan.state != .scanning,
                      !scan.isLabelingCacheActivity
                else { return nil }
                let leftOut = disk.syncTrayWithLatestScan()
                let findings = disk.reviewTrayFindings
                return CleanReview(
                    findings: findings, permanentPaths: router.permanentPaths(in: findings),
                    reportOnly: scan.reportOnlyHolders,
                    holds: trayHolds(scan.cleanHolds, onlyCopiesIn: findings), leftOut: leftOut, owner: .diskReview
                )
            },
            lookAgain: { review, excludedSince in
                let latest = disk.latestFindingsByPath
                disk.syncTrayWithLatestScan()
                // A row another clean took out of the tray is gone, whatever an older scan still lists.
                let now = review.findings.compactMap { latest[$0.path] }
                    .filter { disk.reviewFindingsByPath[$0.path] != nil || $0.riskLevel == .advanced }
                let excluded = Set(ScanDashboardViewModel.findings(review.findings, heldBy: excludedSince).map(\.path))
                return review.refreshed(review.current(
                    in: Dictionary(now.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first }),
                    holds: trayHolds(scan.cleanHolds, onlyCopiesIn: now), excluded: excluded
                ))
            },
            scanWaitNote: CleanTaskText.trayWaitsForScan
        )
    }

    /// The scan's recent-write labels, and the only copies as the tray's own findings name them.
    private static func trayHolds(_ holds: CleanReview.Holds, onlyCopiesIn findings: [ScanFinding]) -> CleanReview.Holds {
        CleanReview.Holds(
            hot: holds.hot, undated: holds.undated, projectHeld: holds.projectHeld,
            projectUnchecked: holds.projectUnchecked,
            onlyCopies: Set(findings.filter(\.mayBeOnlyCopy).map(\.path))
        )
    }
}
