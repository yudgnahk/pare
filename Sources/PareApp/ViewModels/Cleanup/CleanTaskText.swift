import Foundation
import PareCore

/// What a finished clean, its Undo or its failure left to say.
struct CleanTaskResult: Equatable {
    enum Kind: Equatable {
        case cleaned(CleanupOutcome)
        case undone(restored: Int, failed: Int, report: RestoreReport?)
        /// The engine threw; its sentence.
        case failed(String)
    }

    let kind: Kind
    /// Estimate next to the measured gain, when the clean was measured.
    var reclaim: ReclaimSummary? = nil
    var historySaveFailed = false
    var canUndo = false
    /// Everything the clean left because it was in use or could not be checked; the screen lists only the first few.
    var kept: [CleanReview.Kept] = []

    /// Other reasons would be refused again or need the user's own decision, so they are never tried again.
    static func kept(in skipped: [CleanupSkippedItem], risks: [String: RiskLevel]) -> [CleanReview.Kept] {
        skipped.filter { item in
            let reason = CleanupSkipReason(item.error)
            return reason == .inUse || reason == .useUnknown
        }
        .map { CleanReview.Kept(path: $0.path, risk: risks[$0.path] ?? .safe) }
    }

    /// Nil while there is no result: idle, confirming, cleaning or undoing.
    static func kind(
        of state: CleanupCoordinator.CleanupState, outcome: CleanupOutcome?, undoReport: RestoreReport?
    ) -> Kind? {
        switch state {
        case .idle, .confirming, .cleaning, .undoing: return nil
        case .done: return .cleaned(outcome ?? .empty)
        case .undone(let restored, let failed): return .undone(restored: restored, failed: failed, report: undoReport)
        case .error(let message): return .failed(message)
        }
    }
}

/// Words of a Smart Scan clean on the task screen; pure, so each state can be tested.
@MainActor
enum CleanTaskText {
    /// One line of the content, with the symbol the old sheet gave it.
    struct Note: Identifiable, Equatable {
        enum Kind: String, CaseIterable {
            case plain, trash, review, recent, spotlight, problem

            var symbol: String? {
                switch self {
                case .plain: return nil
                case .trash: return "trash"
                case .review, .problem: return "exclamationmark.triangle"
                case .recent: return "arrow.clockwise"
                case .spotlight: return "magnifyingglass"
                }
            }
        }

        let kind: Kind
        let text: String
        var id: String { text }
    }

    static let title = "Clean Selected"
    static let restTitle = "Clean the Rest"
    static let restHelp = "Opens a new Review. History keeps this clean's Undo."
    static let scanAgainForRest = "Scan again to clean the rest."
    static let scanWaitsForReview = "Finish or cancel the clean to scan again."
    static let scanWaitsForClean = "Pare scans again when the clean is done."
    static let nothingLeft = "Nothing left to clean."
    static let otherItems = "Other items"
    static let failedTitle = "Cleaning failed"
    static let undoTitle = "Undo"
    static let undoSymbol = "arrow.uturn.backward"
    static let retryTitle = "Try Again"
    static let trashSymbol = "trash"
    static let onlyCopySymbol = "exclamationmark.shield"
    /// Every SF Symbol this type names; a test checks that each one exists.
    static var symbols: [String] {
        let one = CleanupRouteTotals.Part(count: 1, bytes: 0)
        let routes = [CleanupRouteTotals(permanent: one, trash: .zero), .init(permanent: .zero, trash: one), .empty]
        return Note.Kind.allCases.compactMap(\.symbol) + [undoSymbol, trashSymbol, onlyCopySymbol, otherItemsSymbol] + routes.map(\.icon)
    }

    static func size(_ part: CleanupRouteTotals.Part) -> String {
        ScanReportPresenter.formatFindingSize(bytes: part.bytes, isComplete: part.isSizeComplete)
    }

    // MARK: - Review

    static func reviewHeader(_ review: CleanReview) -> TaskHeaderModel {
        let title = review.isRest ? restTitle : title
        let facts = review.isEmpty ? nothingLeft : review.isRest ? restFacts(review.totals.count) : review.totals.selectedLine
        let said = reviewWarnings(review) + reviewNotes(review).map(\.text) + leftOutLines(review).map(\.text)
        return TaskHeaderModel(
            backTitle: AppDestination.smartScan.title, title: title, facts: facts,
            announcement: ([title, facts] + said).joined(separator: " ")
        )
    }

    /// `3 items the last clean kept`.
    static func restFacts(_ count: Int) -> String { "\(count) item\(count == 1 ? "" : "s") the last clean kept" }

    /// What can't be taken back: one line per possible only copy, then what is deleted for good.
    static func reviewWarnings(_ review: CleanReview) -> [String] {
        review.onlyCopies.map(onlyCopyLine) + [review.totals.freesNowLine].compactMap { $0 }
    }

    /// Never nil: an only copy without its own sentence is still named.
    static func onlyCopyLine(_ finding: ScanFinding) -> String {
        finding.onlyCopyWarning
            ?? "\(URL(fileURLWithPath: finding.path).lastPathComponent): \(ScanDashboardViewModel.onlyCopyReason)"
    }

    static func reviewNotes(_ review: CleanReview) -> [Note] {
        [
            review.totals.movesToTrashLine.map { Note(kind: .trash, text: $0) },
            ScanDashboardViewModel.reviewNotice(count: review.reviewCount).map { Note(kind: .review, text: $0) },
            ScanDashboardViewModel.hotNotice(count: review.hotCount).map { Note(kind: .recent, text: $0) },
            review.mayTriggerSpotlightWork ? Note(kind: .spotlight, text: CleanupRouteTotals.spotlightNotice) : nil,
        ].compactMap { $0 }
    }

    /// One line per reason a refresh took rows out, with those rows behind it.
    static func leftOutLines(_ review: CleanReview) -> [SkipReasonLine] {
        Dictionary(grouping: review.leftOut, by: \.reason).sorted { $0.key < $1.key }.map { reason, rows in
            let paths = rows.map(\.finding.path).sorted()
            return SkipReasonLine(
                text: "\(rows.count) item\(rows.count == 1 ? "" : "s") left out: \(leftOutReason(reason)).",
                count: rows.count, items: paths.prefix(CleanupSkipGroup.itemLimit).map { .init(path: $0) }
            )
        }
    }

    static func leftOutReason(_ reason: CleanReview.LeftOutReason) -> String {
        switch reason {
        case .excluded: return "now excluded from scans"
        case .missing: return "no longer in the scan"
        case .sizeOnly: return "now " + lowercasedFirst(ScanDashboardViewModel.cleanTitle(.sizeOnly))
        case .needsReview: return "now needs your review"
        case .onlyCopy: return lowercasedFirst(ScanDashboardViewModel.onlyCopyReason)
        case .projectHeld: return "project " + lowercasedFirst(ScanDashboardViewModel.recentlyEditedReason)
        case .hot: return lowercasedFirst(ScanDashboardViewModel.writtenRecentlyReason)
        }
    }

    static func lowercasedFirst(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }

    /// Destructive, so never on Return. An empty Review asks nothing and only has Done.
    static func reviewFooter(
        _ review: CleanReview, waitingFor: String?, confirm: @escaping () -> Void
    ) -> TaskFooterModel {
        guard !review.isEmpty else { return TaskFooterModel(leaveTitle: "Done") }
        let totals = review.totals
        return TaskFooterModel(
            note: waitingFor.map(TaskBusyText.waiting(for:)),
            primary: TaskAction(
                title: totals.confirmTitle, symbol: totals.icon, isDestructive: true, isEnabled: waitingFor == nil,
                run: confirm
            ),
            warnings: reviewWarnings(review)
        )
    }

    // MARK: - Review groups

    static func groupTitle(_ group: CleanReview.Group) -> String {
        group.category.map(ScanDashboardViewModel.cleanTitle) ?? otherItems
    }

    /// Site data carries its warning, so no other category is blamed for signing the user out.
    static func groupWarning(_ group: CleanReview.Group) -> String? {
        group.category == .siteData ? ScanDashboardViewModel.cleanSubtitle(.siteData) : nil
    }

    /// Nil when nothing is folded.
    static func foldTitle(_ group: CleanReview.Group) -> String? {
        group.folded.isEmpty ? nil : ScanDashboardViewModel.smallRowsTitle(group.folded.count)
    }

    /// Rows of an opened category drawn at once; the rest come in steps of the same size.
    static let rowStep = 200
    static let reviewTag = "Review"
    static let otherItemsSymbol = "square.stack.3d.down.right"

    /// `Show 200 more`, or the smaller rest.
    static func showMore(left: Int) -> String { "Show \(min(left, rowStep)) more" }

    /// What happens to the row, for its route icon.
    static func routeHelp(_ row: CleanReview.Row) -> String { row.totals.actionSubtitle }

    /// Why the list held the row back; the user ticked it knowing this.
    static func rowNote(_ row: CleanReview.Row) -> String? {
        if row.onlyCopyCount > 0 { return ScanDashboardViewModel.onlyCopyReason }
        if row.isProjectHeld { return ScanDashboardViewModel.recentlyEditedReason }
        return row.isHot ? ScanDashboardViewModel.writtenRecentlyReason : nil
    }

    // MARK: - Progress

    /// The sidebar's and the busy line's words, as before the clean had a screen.
    static func progressLabel(isUndoing: Bool) -> String {
        PageActivity.cleanup(isUndoing ? .undoing : .cleaning)?.label ?? title
    }

    static func progressHeader(isUndoing: Bool) -> TaskHeaderModel {
        let title = isUndoing ? CleanupProgressText.undoing : CleanupProgressText.cleaning
        return TaskHeaderModel(backTitle: AppDestination.smartScan.title, title: title, announcement: title)
    }

    /// Named in the waiting line while the scan's labels have not landed.
    static let checkingActivity = "Checking recent cache activity"
    static let restoringQuitNotice = "Pare is still restoring. Quit again when it is done."

    /// What a refused quit says while the clean or its Undo moves files.
    static func quitNotice(isUndoing: Bool) -> String {
        isUndoing ? restoringQuitNotice : TaskQuitGuard.cleanNotice
    }

    // MARK: - Status

    static func reviewStatus(isRest: Bool = false) -> TaskStatus {
        TaskStatus(destination: .smartScan, kind: .clean, phase: .review, label: isRest ? restTitle : title)
    }

    static func progressStatus(isUndoing: Bool) -> TaskStatus {
        TaskStatus(destination: .smartScan, kind: .clean, phase: .progress, label: progressLabel(isUndoing: isUndoing))
    }

    static func resultStatus(_ result: CleanTaskResult) -> TaskStatus {
        var status = TaskStatus(destination: .smartScan, kind: .clean, phase: .result, label: resultTitle(result))
        status.hasProblems = hasProblems(result)
        return status
    }

    static func hasProblems(_ result: CleanTaskResult) -> Bool {
        switch result.kind {
        case .cleaned(let outcome):
            return outcome.completion != .complete || outcome.skippedCount > 0 || !outcome.skipLines.isEmpty
                || result.historySaveFailed
        case .undone(_, let failed, let report): return failed > 0 || report?.recordSaveFailed == true
        case .failed: return true
        }
    }
}
