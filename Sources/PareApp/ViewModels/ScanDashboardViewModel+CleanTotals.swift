import Foundation
import PareCore

/// One category's share of a clean.
struct CategoryTotal: Equatable {
    let group: CleanCategory
    let part: CleanupRouteTotals.Part
}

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

    /// What a confirm of `kind` takes from each category, in list order; sums to `cleanTotals(for:)`.
    func categoryTotals(for kind: PendingCleanup) -> [CategoryTotal] {
        let groups = Dictionary(cleanRows.map { ($0.id, $0.group) }, uniquingKeysWith: { first, _ in first })
        var parts: [CleanCategory: CleanupRouteTotals.Part] = [:]
        for finding in takenFindings(for: kind) {
            guard let group = selection.folderIdByPath[finding.path].flatMap({ groups[$0] }) else { continue }
            parts[group] = (parts[group] ?? .zero).adding(bytes: finding.sizeBytes, isSizeComplete: finding.isSizeComplete)
        }
        return parts.map { CategoryTotal(group: $0.key, part: $0.value) }.sorted { $0.group < $1.group }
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
        Self.reviewNotice(count: selectedReviewCount - selectedOnlyCopies.count)
    }

    static func reviewNotice(count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1 ? "1 Review item. Check it first." : "\(count) Review items. Check them first."
    }
}
