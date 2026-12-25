import Foundation
import PareCore

// MARK: - The rest of a clean

extension CleanReview {
    /// A path a clean left because it was in use or unchecked, with the risk it was cleaned at.
    struct Kept: Equatable, Sendable {
        let path: String
        let risk: RiskLevel
    }

    /// A second try at `kept`, from a scan made after that clean; a bulk action, so every held row is left out and named.
    static func rest(
        of kept: [Kept], in findings: [String: ScanFinding], reportOnly: ReportOnlyHolders, holds: Holds,
        permanentPaths: Set<String> = [], rows: [CleanRow] = [], folderIdByPath: [String: String] = [:]
    ) -> CleanReview {
        let riskBefore = Dictionary(kept.map { ($0.path, $0.risk) }, uniquingKeysWith: { first, _ in first })
        let found = riskBefore.keys.sorted().compactMap { findings[$0] }.filter { $0.category != .diagnostics }
        let listed = found.filter { $0.riskLevel != .advanced }
        let folders = found.filter { $0.reportOnlyInside != nil }.map(LeftOut.measuredOnly)
        let leftOut = listed.compactMap { finding in
            bulkHold(on: finding, riskBefore: riskBefore[finding.path], holds: holds)
                .map { LeftOut(finding: finding, reason: $0) }
        }
        let held = Set(leftOut.map(\.finding.path))
        return CleanReview(
            findings: listed.filter { !held.contains($0.path) }, permanentPaths: permanentPaths,
            reportOnly: reportOnly, holds: .none, rows: rows, folderIdByPath: folderIdByPath,
            leftOut: folders + leftOut, isRest: true
        )
    }

    /// Why no bulk action may take the row; nil when one may.
    private static func bulkHold(on finding: ScanFinding, riskBefore: RiskLevel?, holds: Holds) -> LeftOutReason? {
        if finding.mayBeOnlyCopy || holds.onlyCopies.contains(finding.path) { return .onlyCopy }
        if finding.riskLevel == .review, riskBefore != .review { return .needsReview }
        if holds.projectHeld.contains(finding.path) { return holds.projectReason(for: finding.path) }
        return holds.hot.contains(finding.path) ? .hot : nil
    }
}
