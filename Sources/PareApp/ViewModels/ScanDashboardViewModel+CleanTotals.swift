import Foundation
import PareCore

// MARK: - Deletion route totals (action bar and confirmation sheet)

extension ScanDashboardViewModel {
    var selectedTotals: CleanupRouteTotals { selection.selectedTotals }

    /// Totals of exactly the findings a confirm of `kind` cleans, routed by the scan-time index of the engine's rule.
    func cleanTotals(for kind: PendingCleanup) -> CleanupRouteTotals {
        CleanupRouteTotals(findings: takenFindings(for: kind)) { permanentPaths.contains($0.path) ? .permanent : .trash }
    }

    /// `quickClean` drops `.review`, and no clean takes `.advanced`.
    private func takenFindings(for kind: PendingCleanup) -> [ScanFinding] {
        (findingsToClean(for: kind) ?? []).filter { finding in
            finding.riskLevel == .safe || (kind != .quick && finding.riskLevel == .review)
        }
    }

    // MARK: Confirmation copy

    /// Quick and Deep Clean ignore the ticks, so their sheets say how many unticked items they take.
    func untickedNotice(for kind: PendingCleanup) -> String? {
        let count = takenFindings(for: kind).filter { !selection.isSelected(path: $0.path) }.count
        guard count > 0 else { return nil }
        return "Includes \(count) unticked item\(count == 1 ? "" : "s")."
    }

    /// Ticked possible only copies; the Clean Selected sheet names each one.
    var selectedOnlyCopies: [ScanFinding] {
        heldOnlyCopyPaths.filter(selection.isSelected(path:)).sorted().compactMap { findingsByPath[$0] }
    }

    /// Ticked Review items that have no warning line of their own.
    var selectedReviewNotice: String? {
        let count = selectedReviewCount - selectedOnlyCopies.count
        guard count > 0 else { return nil }
        return "\(count) Review item\(count == 1 ? "" : "s"), may include site data"
    }
}
