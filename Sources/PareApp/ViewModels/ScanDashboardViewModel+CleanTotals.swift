import Foundation
import PareCore

// MARK: - Deletion route totals (action bar and confirmation sheet)

extension ScanDashboardViewModel {
    var selectedTotals: CleanupRouteTotals { selection.selectedTotals }

    /// Totals of exactly the findings a confirm of `kind` cleans, routed by the scan-time index of the engine's rule.
    func cleanTotals(for kind: PendingCleanup) -> CleanupRouteTotals {
        let findings = (findingsToClean(for: kind) ?? []).filter { finding in
            // `quickClean` drops `.review`, and no clean takes `.advanced`.
            finding.riskLevel == .safe || (kind != .quick && finding.riskLevel == .review)
        }
        return CleanupRouteTotals(findings: findings) { permanentPaths.contains($0.path) ? .permanent : .trash }
    }
}
