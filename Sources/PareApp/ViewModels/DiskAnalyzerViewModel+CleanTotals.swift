import Foundation
import PareCore

extension DiskAnalyzerViewModel {
    /// Totals for the tray's sheet; `confirmReviewCleanup` drops `.advanced` findings too.
    var reviewCleanupTotals: CleanupRouteTotals {
        coordinator.router.totals(for: reviewTrayFindings.filter { $0.riskLevel != .advanced })
    }

    var cleanupOutcome: CleanupOutcome { coordinator.lastOutcome ?? .empty }
}
