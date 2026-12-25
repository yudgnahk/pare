import Foundation
import PareCore

// MARK: - Clean candidates

extension ScanDashboardViewModel {
    /// Whether a clean may be asked for; `CleanTaskModel.open` ignores the click otherwise.
    var canRequestCleanup: Bool {
        Self.cleanupActionsEnabled(
            state: state, isCleaning: cleanup.isCleaning, isUndoing: cleanup.isUndoing,
            isLabelingCacheActivity: isLabelingCacheActivity
        )
    }

    /// Mirrors the guard in `CleanTaskModel.open`.
    static func cleanupActionsEnabled(
        state: ScanState, isCleaning: Bool, isUndoing: Bool, isLabelingCacheActivity: Bool
    ) -> Bool {
        state == .success && !isCleaning && !isUndoing && !isLabelingCacheActivity
    }
    var isCleaning: Bool { cleanup.isCleaning }
    var isUndoing: Bool { cleanup.isUndoing }

    var selectedCandidatesCount: Int { selection.selectedCount }
    var selectedCandidatesBytes: Int64 { selection.selectedBytes }
    var selectedReviewCount: Int { selection.selectedReviewCount }
}

// MARK: - What a clean takes

extension ScanDashboardViewModel {
    /// What a Review freezes for the engine; nil while labels are pending, so no hot row is sent unlabeled.
    func findingsToClean(for kind: PendingCleanup) -> [ScanFinding]? {
        guard !isLabelingCacheActivity else { return nil }
        switch kind {
        case .selected:
            // Expand folder ids → paths only here (background-friendly), not during UI scroll.
            return selectedFindingsForClean()
        case .diskReview:
            return nil
        }
    }
}
