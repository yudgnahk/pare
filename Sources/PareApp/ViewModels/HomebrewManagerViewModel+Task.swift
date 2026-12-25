import Combine
import Foundation
import PareCore

/// The Homebrew task as the shell sees it while it waits in Review; pure, so each pending kind can be tested.
enum BrewTaskText {
    typealias Pending = HomebrewManagerViewModel.PendingConfirmation

    static let uninstallSymbol = "trash"
    /// Every SF Symbol this type names; a test checks that each one exists.
    static let symbols = [uninstallSymbol]

    /// Upgrades belong to the updates task and never get a status here.
    static func status(pending: Pending?) -> TaskStatus? {
        guard let pending, pending.action.opensReview, let title = reviewTitle(pending) else { return nil }
        return TaskStatus(destination: .homebrew, kind: .brewBatch, phase: .review, label: title)
    }

    private static func reviewTitle(_ pending: Pending) -> String? {
        BrewUninstallReviewText(pending)?.title ?? BrewAdoptReviewText(pending)?.title
    }

    /// Not destructive, so the primary keeps Return; off until Homebrew has answered and when it takes no app.
    static func adoptFooter(_ text: BrewAdoptReviewText, waitingFor: String?, confirm: @escaping () -> Void) -> TaskFooterModel {
        TaskFooterModel(
            note: text.note ?? waitingFor.map(TaskBusyText.waiting(for:)),
            primary: TaskAction(
                title: BrewAdoptReviewText.primaryTitle, isEnabled: text.canConfirm && waitingFor == nil, run: confirm
            )
        )
    }

    /// Destructive, so the frame gives the primary no Return: Homebrew deletes for good.
    static func footer(
        _ text: BrewUninstallReviewText, canConfirm: Bool, waitingFor: String?, confirm: @escaping () -> Void
    ) -> TaskFooterModel {
        TaskFooterModel(
            note: waitingFor.map(TaskBusyText.waiting(for:)),
            primary: TaskAction(
                title: text.primaryTitle, symbol: uninstallSymbol, isDestructive: true,
                isEnabled: canConfirm && waitingFor == nil, run: confirm
            ),
            warnings: text.warnings
        )
    }

    /// Why a second request did nothing.
    static func finishFirst(_ label: String) -> String { "Finish “\(label)” first." }

    /// Why a request did nothing while a Result waits to be read.
    static func closeFirst(_ label: String) -> String { "Close “\(label)” first." }

    /// Review while the question waits, then the run's own phase; nil when Homebrew has no task.
    static func status(
        pending: Pending?, run: BrewTaskRun?, state: HomebrewManagerViewModel.OperationState,
        leaving: BrewLeaveTask? = nil, asksForceQuit: Bool = false, cleanup: BrewCleanupTask? = nil
    ) -> TaskStatus? {
        status(pending: pending)
            ?? BrewLeaveText.status(leaving: leaving, state: state, asksForceQuit: asksForceQuit)
            ?? BrewCleanupText.status(cleanup)
            ?? run.flatMap { BrewRunText.status(run: $0, state: state) }
    }
}

extension HomebrewManagerViewModel.ConfirmationAction {
    /// True when the task screen asks; an upgrade still opens the confirmation sheet.
    var opensReview: Bool {
        switch self {
        case .uninstallFormulae, .uninstallCasks, .adoptApps: return true
        case .upgradePackages: return false
        }
    }
}

extension HomebrewManagerViewModel: TaskFlow {
    /// Built from the sent value: `@Published` sends before the property changes.
    var taskStatus: AnyPublisher<TaskStatus?, Never> {
        let others = $leaving.combineLatest($forceQuitQuestion.map { $0 != nil }, $cleanup)
        return $pendingConfirmation.combineLatest($taskRun, $operationState, others)
            .map { BrewTaskText.status(pending: $0, run: $1, state: $2, leaving: $3.0, asksForceQuit: $3.1, cleanup: $3.2) }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    /// The label of a Review that waits for its answer.
    var waitingReview: String? { BrewTaskText.status(pending: pendingConfirmation)?.label }

    /// The task that holds the screen: a Review, a run or its unread Result.
    var shownTask: TaskStatus? {
        BrewTaskText.status(
            pending: pendingConfirmation, run: taskRun, state: operationState,
            leaving: leaving, asksForceQuit: forceQuitQuestion != nil, cleanup: cleanup
        )
    }

    func leaveTask() {
        if waitingReview != nil {
            cancelConfirmation()
        } else if leaving?.isStarted == false {
            cancelLeaveHomebrew()
        } else if hasTaskRun {
            // Done reads Homebrew again like the sheet's button did; a run in Progress stays.
            dismissOperation()
        } else if cleanup != nil {
            closeCleanup()
        } else {
            return
        }
        // A reload that waited for the task runs now.
        if needsReload { loadIfNeeded() }
    }

    /// The casks say again whether their apps are on disk; an adopt asks Homebrew again. The targets stay as agreed.
    func refreshReview() {
        if cleanup != nil { return refreshCleanupReview() }
        guard waitingReview != nil, let pending = pendingConfirmation else { return }
        guard pending.action == .adoptApps else { return pendingConfirmation = pending }
        pendingConfirmation = pending.rechecking()
        checkAdopt()
    }

    /// True when a Review, a run or an unread Result holds the screen; the request then does nothing and the shell says why.
    func refusesWhileTaskShows() -> Bool {
        guard let shown = shownTask else { return false }
        onRefusedRequest(shown.phase == .result ? BrewTaskText.closeFirst(shown.label) : BrewTaskText.finishFirst(shown.label))
        return true
    }

    /// The confirmation that still opens as a sheet: an upgrade.
    var sheetConfirmation: PendingConfirmation? {
        get { pendingConfirmation.flatMap { $0.action.opensReview ? nil : $0 } }
        set { if newValue == nil, sheetConfirmation != nil { cancelConfirmation() } }
    }
}
