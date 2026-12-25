import Combine
import Foundation
import PareCore

/// The Homebrew task as the shell sees it while it waits in Review; pure, so each pending kind can be tested.
enum BrewTaskText {
    typealias Pending = HomebrewManagerViewModel.PendingConfirmation

    /// Upgrades belong to the updates task and never get a status here.
    static func status(pending: Pending?) -> TaskStatus? {
        guard let pending, pending.action.opensReview, let text = BrewUninstallReviewText(pending) else { return nil }
        return TaskStatus(destination: .homebrew, kind: .brewBatch, phase: .review, label: text.title)
    }

    /// Destructive, so the frame gives the primary no Return: Homebrew deletes for good.
    static func footer(
        _ text: BrewUninstallReviewText, canConfirm: Bool, waitingFor: String?, confirm: @escaping () -> Void
    ) -> TaskFooterModel {
        TaskFooterModel(
            note: waitingFor.map(TaskBusyText.waiting(for:)),
            primary: TaskAction(
                title: text.primaryTitle, symbol: "trash", isDestructive: true,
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
    static func status(pending: Pending?, run: BrewTaskRun?, state: HomebrewManagerViewModel.OperationState) -> TaskStatus? {
        status(pending: pending) ?? run.flatMap { BrewRunText.status(run: $0, state: state) }
    }
}

extension HomebrewManagerViewModel.ConfirmationAction {
    /// True when the task screen asks; the others still open the confirmation sheet.
    var opensReview: Bool {
        switch self {
        case .uninstallFormulae, .uninstallCasks: return true
        case .upgradePackages, .adoptApps: return false
        }
    }
}

extension HomebrewManagerViewModel: TaskFlow {
    /// Built from the sent value: `@Published` sends before the property changes.
    var taskStatus: AnyPublisher<TaskStatus?, Never> {
        $pendingConfirmation.combineLatest($taskRun, $operationState)
            .map { BrewTaskText.status(pending: $0, run: $1, state: $2) }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    /// The label of a Review that waits for its answer.
    var waitingReview: String? { BrewTaskText.status(pending: pendingConfirmation)?.label }

    /// The task that holds the screen: a Review, a run or its unread Result.
    var shownTask: TaskStatus? {
        BrewTaskText.status(pending: pendingConfirmation, run: taskRun, state: operationState)
    }

    func leaveTask() {
        if waitingReview != nil {
            cancelConfirmation()
        } else if taskRun != nil {
            // Done reads Homebrew again like the sheet's button did; a run in Progress stays.
            dismissOperation()
        } else {
            return
        }
        // A reload that waited for the task runs now.
        if needsReload { loadIfNeeded() }
    }

    /// The casks say again whether their apps are on disk; the targets stay as agreed.
    func refreshReview() {
        guard waitingReview != nil else { return }
        let pending = pendingConfirmation
        pendingConfirmation = pending
    }

    /// True when a Review, a run or an unread Result holds the screen; the request then does nothing and the shell says why.
    func refusesWhileTaskShows() -> Bool {
        guard let shown = shownTask else { return false }
        onRefusedRequest(shown.phase == .result ? BrewTaskText.closeFirst(shown.label) : BrewTaskText.finishFirst(shown.label))
        return true
    }

    /// The confirmation that still opens as a sheet: upgrades and adopt.
    var sheetConfirmation: PendingConfirmation? {
        get { pendingConfirmation.flatMap { $0.action.opensReview ? nil : $0 } }
        set { if newValue == nil, sheetConfirmation != nil { cancelConfirmation() } }
    }
}
