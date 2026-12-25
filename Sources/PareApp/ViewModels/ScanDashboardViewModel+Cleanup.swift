import Foundation
import PareCore

// MARK: - Clean candidates

extension ScanDashboardViewModel {
    var cleanupState: CleanupCoordinator.CleanupState { cleanup.state }

    /// Whether clean actions may be requested; the request methods silently ignore clicks otherwise.
    var canRequestCleanup: Bool {
        Self.cleanupActionsEnabled(
            state: state, isCleaning: cleanup.isCleaning, isUndoing: cleanup.isUndoing,
            isLabelingCacheActivity: isLabelingCacheActivity
        )
    }

    /// Mirrors the guard in `requestQuickClean`/`requestDeepClean`/`requestCleanSelected`.
    static func cleanupActionsEnabled(
        state: ScanState, isCleaning: Bool, isUndoing: Bool, isLabelingCacheActivity: Bool
    ) -> Bool {
        state == .success && !isCleaning && !isUndoing && !isLabelingCacheActivity
    }
    var isCleaning: Bool { cleanup.isCleaning }
    var isUndoing: Bool { cleanup.isUndoing }
    var canUndo: Bool { cleanup.canUndo }

    /// Drives the single cleanup confirmation sheet (`.sheet(item:)`); hides Disk Analyzer requests.
    var pendingCleanup: PendingCleanup? {
        get { cleanup.pending.flatMap { $0.isSmartScan ? $0 : nil } }
        set {
            if let newValue {
                guard newValue.isSmartScan else { return }
                cleanup.pending = newValue
            } else if pendingCleanup != nil {
                // Escape nils the binding before onDismiss, so this path must reset state too.
                cleanup.cancelPending()
            }
        }
    }

    /// Number of safe-risk findings from the last scan (Quick Clean candidates).
    var quickCleanCandidatesCount: Int { candidateStats.safeCount }
    var quickCleanCandidatesBytes: Int64 { candidateStats.safeBytes }

    /// Deep Clean candidates: safe + review-risk findings.
    var deepCleanCandidatesCount: Int { candidateStats.deepCount }
    var deepCleanCandidatesBytes: Int64 { candidateStats.deepBytes }

    var reviewRiskCandidatesCount: Int { candidateStats.reviewCount }

    var selectedCandidatesCount: Int { selection.selectedCount }
    var selectedCandidatesBytes: Int64 { selection.selectedBytes }
    var selectedReviewCount: Int { selection.selectedReviewCount }

    /// True when a quick clean is large enough that Spotlight may busy-update for a while.
    var quickCleanMayTriggerSpotlightWork: Bool {
        ScanPolicy.shouldWarnAboutSpotlightIndexing(
            itemCount: quickCleanCandidatesCount,
            totalBytes: quickCleanCandidatesBytes
        )
    }

    var deepCleanMayTriggerSpotlightWork: Bool {
        ScanPolicy.shouldWarnAboutSpotlightIndexing(
            itemCount: deepCleanCandidatesCount,
            totalBytes: deepCleanCandidatesBytes
        )
    }

    var selectedCleanMayTriggerSpotlightWork: Bool {
        ScanPolicy.shouldWarnAboutSpotlightIndexing(
            itemCount: selectedCandidatesCount,
            totalBytes: selectedCandidatesBytes
        )
    }
}

// MARK: - Cleanup actions

extension ScanDashboardViewModel {
    func requestQuickClean() {
        guard !latestFindingsSnapshot.isEmpty, canRequestScanCleanup else { return }
        cleanup.request(.quick)
    }

    func requestDeepClean() {
        guard !latestFindingsSnapshot.isEmpty, canRequestScanCleanup else { return }
        cleanup.request(.deep)
    }

    func requestCleanSelected() {
        guard selectedCandidatesCount > 0, canRequestScanCleanup else { return }
        cleanup.request(.selected)
    }

    private var canRequestScanCleanup: Bool { state == .success && !isLabelingCacheActivity }

    /// One confirm path for all three cleanup kinds (was three duplicate bodies).
    func confirmPendingCleanup() {
        guard let kind = pendingCleanup else { return }
        guard state == .success else {
            cleanup.pending = nil
            return
        }
        guard let findings = findingsToClean(for: kind) else { return }
        cleanup.confirm(kind, findings: findings)
    }

    /// What `confirmPendingCleanup` sends the engine; nil while labels are pending, so no hot row is sent unlabeled.
    func findingsToClean(for kind: PendingCleanup) -> [ScanFinding]? {
        guard !isLabelingCacheActivity else { return nil }
        switch kind {
        case .quick, .deep:
            return bulkCleanFindings
        case .selected:
            // Expand folder ids → paths only here (background-friendly), not during UI scroll.
            return selectedFindingsForClean()
        case .diskReview:
            return nil
        }
    }

    func cancelPendingCleanup() {
        guard pendingCleanup != nil else { return }
        cleanup.cancelPending()
    }

    func undoLastCleanup() {
        cleanup.undoLastCleanup()
    }

    func dismissCleanupResult() {
        cleanup.dismissResult()
    }
}
