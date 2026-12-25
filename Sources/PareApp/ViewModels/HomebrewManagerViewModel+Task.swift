import Combine
import Foundation
import PareCore

/// The Homebrew task as the shell sees it; pure, so each pending kind can be tested.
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
        $pendingConfirmation
            .map { BrewTaskText.status(pending: $0) }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    /// The label of a Review that waits for its answer.
    var waitingReview: String? { BrewTaskText.status(pending: pendingConfirmation)?.label }

    func leaveTask() {
        guard waitingReview != nil else { return }
        cancelConfirmation()
        // A reload that waited for the Review runs now.
        if needsReload { loadIfNeeded() }
    }

    /// The casks say again whether their apps are on disk; the targets stay as agreed.
    func refreshReview() {
        guard waitingReview != nil else { return }
        let pending = pendingConfirmation
        pendingConfirmation = pending
    }

    /// True when a Review waits; the request then does nothing and the shell says why.
    func refusesWhileReviewWaits() -> Bool {
        guard let label = waitingReview else { return false }
        onRefusedRequest(BrewTaskText.finishFirst(label))
        return true
    }

    /// The confirmation that still opens as a sheet: upgrades and adopt.
    var sheetConfirmation: PendingConfirmation? {
        get { pendingConfirmation.flatMap { $0.action.opensReview ? nil : $0 } }
        set { if newValue == nil, sheetConfirmation != nil { cancelConfirmation() } }
    }
}
