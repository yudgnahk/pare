import Foundation
import PareCore

/// What a clean takes, fixed when its Review opened; the engine gets `findings` and nothing else.
struct CleanReview: Sendable {
    /// Paths the list holds back, as read at one moment.
    struct Holds: Equatable, Sendable {
        /// Written to recently, by its cache label.
        var hot: Set<String> = []
        /// Hot with no known last write; the "written to" line does not count them, as on the list.
        var undated: Set<String> = []
        var projectHeld: Set<String> = []
        /// The part of `projectHeld` nobody could check for recent edits.
        var projectUnchecked: Set<String> = []
        var onlyCopies: Set<String> = []

        static let none = Holds()

        /// Why a path in `projectHeld` is held.
        func projectReason(for path: String) -> LeftOutReason {
            projectUnchecked.contains(path) ? .projectUnchecked : .projectHeld
        }

        func limited(to paths: Set<String>) -> Holds {
            Holds(
                hot: hot.intersection(paths), undated: undated.intersection(paths),
                projectHeld: projectHeld.intersection(paths), projectUnchecked: projectUnchecked.intersection(paths),
                onlyCopies: onlyCopies.intersection(paths)
            )
        }
    }

    /// The scan as it stands when the Review is looked at again.
    struct Current: Equatable, Sendable {
        var holds = Holds.none
        /// Paths whose finding is `.advanced` now.
        var advanced: Set<String> = []
        /// The part of `advanced` held back for something inside the folder.
        var reportOnlyInside: [String: ReportOnlyNote] = [:]
        /// Frozen as safe, `.review` now.
        var needsReview: Set<String> = []
        var excluded: Set<String> = []
        /// Paths the scan no longer lists, for a reason other than an exclusion.
        var missing: Set<String> = []
        /// What the scan measures now, by path.
        var sizes: [String: Size] = [:]
    }

    /// The scan as `latest` lists the rows now; `excluded` are the rows an exclusion made after the freeze holds.
    func current(in latest: [String: ScanFinding], holds: Holds, excluded: Set<String>) -> Current {
        let paths = findings.map(\.path)
        let safe = findings.filter { $0.riskLevel == .safe }.map(\.path)
        return Current(
            holds: holds,
            advanced: Set(paths.filter { latest[$0]?.riskLevel == .advanced }),
            reportOnlyInside: Dictionary(
                paths.compactMap { path in latest[path]?.reportOnlyInside.map { (path, $0) } },
                uniquingKeysWith: { first, _ in first }
            ),
            needsReview: Set(safe.filter { latest[$0]?.riskLevel == .review }),
            excluded: excluded,
            missing: Set(paths.filter { latest[$0] == nil }).subtracting(excluded),
            sizes: Dictionary(
                paths.compactMap { path in
                    latest[path].map { (path, Size(bytes: $0.sizeBytes, isComplete: $0.isSizeComplete)) }
                },
                uniquingKeysWith: { first, _ in first }
            )
        )
    }

    struct Size: Equatable, Sendable {
        let bytes: Int64
        let isComplete: Bool
    }

    /// Why a row left the Review after it opened; the order is the one they are said in.
    enum LeftOutReason: Int, CaseIterable, Comparable, Sendable {
        case excluded, missing, reportOnlyInside, sizeOnly, needsReview, onlyCopy, projectHeld, projectUnchecked, hot

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    struct LeftOut: Sendable {
        let finding: ScanFinding
        let reason: LeftOutReason
        /// What only this row can say, such as the file that holds it.
        var detail: String? = nil

        /// For a finding the scan only measures now.
        static func measuredOnly(_ finding: ScanFinding) -> LeftOut {
            let note = finding.reportOnlyInside
            return LeftOut(finding: finding, reason: note == nil ? .sizeOnly : .reportOnlyInside, detail: note?.name)
        }
    }

    let findings: [ScanFinding]
    /// Frozen paths the engine's rule deletes for good.
    let permanentPaths: Set<String>
    /// Folders held back by the scan the rows came from; a newer scan never replaces it, it only takes rows out.
    let reportOnly: ReportOnlyHolders
    /// The holds at the freeze: a row in them was ticked knowing it.
    let holds: Holds
    /// Rows a refresh took out; they never come back.
    let leftOut: [LeftOut]
    /// The list's rows that hold a frozen path, by folder id.
    let rowsById: [String: CleanRow]
    let folderIdByPath: [String: String]
    /// A second try at what the last clean kept, not the page's selection.
    let isRest: Bool
    /// Whose Review it is: the words and the page it covers follow from it.
    let owner: CleanOwner

    init(
        findings: [ScanFinding], permanentPaths: Set<String>, reportOnly: ReportOnlyHolders, holds: Holds = .none,
        rows: [CleanRow] = [], folderIdByPath: [String: String] = [:], leftOut: [LeftOut] = [], isRest: Bool = false,
        owner: CleanOwner = .selected
    ) {
        // The engine refuses `.advanced` too; a Review must not even show one.
        let frozen = findings.filter { $0.riskLevel != .advanced }
        let paths = Set(frozen.map(\.path))
        let folders = folderIdByPath.filter { paths.contains($0.key) }
        let folderIds = Set(folders.values)
        self.init(
            findings: frozen, permanentPaths: permanentPaths.intersection(paths), reportOnly: reportOnly,
            holds: holds.limited(to: paths), leftOut: leftOut.filter { !paths.contains($0.finding.path) },
            rowsById: Dictionary(
                rows.filter { folderIds.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
            ),
            folderIdByPath: folders, isRest: isRest, owner: owner
        )
    }

    private init(
        findings: [ScanFinding], permanentPaths: Set<String>, reportOnly: ReportOnlyHolders, holds: Holds,
        leftOut: [LeftOut], rowsById: [String: CleanRow], folderIdByPath: [String: String], isRest: Bool, owner: CleanOwner
    ) {
        self.findings = findings
        self.permanentPaths = permanentPaths
        self.reportOnly = reportOnly
        self.holds = holds
        self.leftOut = leftOut
        self.rowsById = rowsById
        self.folderIdByPath = folderIdByPath
        self.isRest = isRest
        self.owner = owner
    }

    // MARK: - What the Review says

    /// True when a refresh left nothing to clean.
    var isEmpty: Bool { findings.isEmpty }

    func route(for finding: ScanFinding) -> DeletionRoute {
        permanentPaths.contains(finding.path) ? .permanent : .trash
    }

    var totals: CleanupRouteTotals { CleanupRouteTotals(findings: findings, route: route(for:)) }

    /// Possible only copies in the clean; each is named on its own.
    var onlyCopies: [ScanFinding] {
        findings.filter { holds.onlyCopies.contains($0.path) }.sorted { $0.path < $1.path }
    }

    /// Review items without a warning line of their own.
    var reviewCount: Int {
        findings.filter { $0.riskLevel == .review && !holds.onlyCopies.contains($0.path) }.count
    }

    /// Rows ticked although written to or edited recently.
    var hotCount: Int {
        let counted = holds.hot.union(holds.projectHeld.subtracting(holds.projectUnchecked))
            .subtracting(holds.onlyCopies).subtracting(holds.undated)
        return findings.filter { counted.contains($0.path) }.count
    }

    /// Rows ticked although nobody could check their project for recent edits; `hotCount` leaves them out.
    var uncheckedCount: Int { findings.filter { holds.projectUnchecked.contains($0.path) }.count }

    var mayTriggerSpotlightWork: Bool {
        let totals = totals
        return ScanPolicy.shouldWarnAboutSpotlightIndexing(itemCount: totals.count, totalBytes: totals.bytes)
    }

    // MARK: - Looking again

    /// Takes out every row that changed for the worse since the freeze and takes the sizes of a newer scan; never adds a
    /// row, never brings one back.
    func refreshed(_ current: Current) -> CleanReview {
        let fresh = findings.compactMap { finding in
            newReason(for: finding.path, in: current).map { reason in
                let note = reason == .reportOnlyInside ? current.reportOnlyInside[finding.path] : nil
                return LeftOut(finding: finding, reason: reason, detail: note?.name)
            }
        }
        let resized = findings.contains { finding in current.sizes[finding.path].map { !finding.has($0) } ?? false }
        guard !fresh.isEmpty || resized else { return self }
        let gone = Set(fresh.map(\.finding.path))
        return CleanReview(
            findings: findings.filter { !gone.contains($0.path) }.map { $0.sized(current.sizes[$0.path]) },
            permanentPaths: permanentPaths.subtracting(gone), reportOnly: reportOnly, holds: holds,
            leftOut: leftOut + fresh, rowsById: rowsById, folderIdByPath: folderIdByPath, isRest: isRest, owner: owner
        )
    }

    /// Nil for a row that is as it was at the freeze.
    private func newReason(for path: String, in current: Current) -> LeftOutReason? {
        if current.excluded.contains(path) { return .excluded }
        if current.missing.contains(path) { return .missing }
        if current.reportOnlyInside[path] != nil { return .reportOnlyInside }
        if current.advanced.contains(path) { return .sizeOnly }
        if current.needsReview.contains(path) { return .needsReview }
        if current.holds.onlyCopies.contains(path), !holds.onlyCopies.contains(path) { return .onlyCopy }
        if current.holds.projectHeld.contains(path), !holds.projectHeld.contains(path) {
            return current.holds.projectReason(for: path)
        }
        if current.holds.hot.contains(path), !holds.hot.contains(path) { return .hot }
        return nil
    }
}

private extension ScanFinding {
    func has(_ size: CleanReview.Size) -> Bool { sizeBytes == size.bytes && isSizeComplete == size.isComplete }

    /// The same finding with another size; nil keeps it.
    func sized(_ size: CleanReview.Size?) -> ScanFinding {
        guard let size, !has(size) else { return self }
        return ScanFinding(
            category: category, riskLevel: riskLevel, reason: reason, path: path, sizeBytes: size.bytes,
            lastUsed: lastUsed, confidence: confidence, annotations: annotations, isSizeComplete: size.isComplete
        )
    }
}
