import Foundation
import PareCore

extension ScanDashboardViewModel {
    /// Fully prepared scan UI payload. Built off the main actor so large scans
    /// do not freeze the app at finalize (macOS “Not Responding”).
    struct PreparedScanResults: Sendable {
        let findings: [ScanFinding]
        let findingsByPath: [String: ScanFinding]
        /// Findings the engine would delete for good.
        let permanentPaths: Set<String>
        let aggregate: FolderAggregate
        let summaries: [SummaryItem]
        let sortedTopFindings: [FindingItem]
        /// Empty when `SmartScanFeatures.ownerView` is off.
        let ownerSections: [OwnerSection]
        /// Resolved owners, reused when an exclusion rebuilds the groups.
        let ownerByFolderPath: [String: FolderOwner]
        /// Empty when `SmartScanFeatures.ownerView` is off.
        let cleanRows: [CleanRow]
        let appIconPathByOwnerKey: [String: String]
        let candidateStats: CandidateStats
        let totalReclaimableBytes: Int64
        /// True when some reclaimable finding's size is a lower bound (sizing hit its deadline).
        let isTotalSizePartial: Bool
        let scanWarnings: [String]
        let unreadablePlaces: UnreadablePlaces
        /// Rendered paths that existed on disk at scan finish (reveal button state).
        /// Precomputed here so SwiftUI row bodies never call FileManager.
        let revealablePaths: Set<String>
    }

    /// Pure post-scan aggregation — safe to call from a background task. Nil `owners` keeps the legacy feed.
    nonisolated static func prepareScanResults(
        from report: ScanReport, owners: OwnerInputs?, router: CleanupRouter,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> PreparedScanResults {
        let findings = report.findings
        let base = FolderRollup.buildAggregate(from: findings)
        let resolver = owners.map { ownerResolver(for: base, inputs: $0) }
        let owned = ownerResults(aggregate: base, findings: findings, resolver: resolver, home: router.homeDirectory)
        let aggregate = owned.aggregate
        let pathIndex = Dictionary(findings.map { ($0.path, $0) }, uniquingKeysWith: { _, last in last })
        let partialCategories = ScanReport.categoriesWithPartialSizes(in: findings)
        let summaries: [SummaryItem] = report.summaries.map { summary in
            SummaryItem(
                summary: summary,
                folderCount: aggregate.rowsByCategory[summary.category]?.count ?? 0,
                hasPartialSize: partialCategories.contains(summary.category)
            )
        }
        let sortedTopFindings = largestItemsSorted(from: findings, limit: 40)
        let revealablePaths = existingPaths(
            aggregate: aggregate,
            cleanRows: owned.cleanRows,
            topFindings: sortedTopFindings
        )
        let iconPaths = owners.map { appIconPaths(for: owned.cleanRows, index: $0.installedApps) } ?? [:]
        return PreparedScanResults(
            findings: findings,
            findingsByPath: pathIndex,
            permanentPaths: router.permanentPaths(in: findings),
            aggregate: aggregate,
            summaries: summaries,
            sortedTopFindings: sortedTopFindings,
            ownerSections: owned.sections,
            ownerByFolderPath: owned.ownerByFolderPath,
            cleanRows: owned.cleanRows,
            appIconPathByOwnerKey: iconPaths,
            candidateStats: CandidateStats.compute(from: findings),
            totalReclaimableBytes: report.totalReclaimableBytes,
            isTotalSizePartial: report.hasPartialSizes,
            scanWarnings: makeScanWarnings(from: report),
            unreadablePlaces: UnreadablePlaces(paths: report.unreadableLocations, home: home),
            revealablePaths: revealablePaths
        )
    }

    /// Failed and unfinished rules; unread places are worded by `unreadPlacesWarning`.
    nonisolated static func makeScanWarnings(from report: ScanReport) -> [String] {
        var warnings: [String] = []
        for failure in report.ruleFailures {
            warnings.append("\(failure.ruleTitle) failed: \(failure.message)")
        }
        for incomplete in report.incompleteRules {
            warnings.append("\(incomplete.ruleTitle): scan incomplete, results are partial. \(incomplete.message)")
        }
        return warnings
    }

    /// Nil while the Full Disk Access card shows: the card names the places, next to the button that fixes it.
    nonisolated static func unreadPlacesWarning(
        _ places: UnreadablePlaces, access: FullDiskAccessStatus, cardShown: Bool
    ) -> String? {
        cardShown ? nil : places.warning(accessGranted: access == .granted)
    }

    var shownScanWarnings: [String] {
        let unread = Self.unreadPlacesWarning(
            unreadablePlaces, access: permissions.status, cardShown: showFullDiskAccessBanner
        )
        return [unread].compactMap { $0 } + scanWarnings
    }

    /// Stats every rendered path once, off the main actor, so row bodies never touch the disk.
    nonisolated static func existingPaths(
        aggregate: FolderAggregate,
        cleanRows: [CleanRow],
        topFindings: [FindingItem]
    ) -> Set<String> {
        let rendered = aggregate.rowsByCategory.values.flatMap { $0.map(\.folderPath) }
            + cleanRows.map(\.record.folderPath)
            + topFindings.map(\.path)
        return Set(rendered).filter { FileManager.default.fileExists(atPath: $0) }
    }
}
