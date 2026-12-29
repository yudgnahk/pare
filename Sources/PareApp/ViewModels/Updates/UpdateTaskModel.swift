import Combine
import Foundation
import PareCore

/// The update task: its Review lives here, its run in `HomebrewManagerViewModel`, which publishes no status for an upgrade.
@MainActor
final class UpdateTaskModel: ObservableObject, TaskFlow {
    /// From the request until the run has started.
    @Published private(set) var review: UpdateReview?
    let homebrew: HomebrewManagerViewModel
    /// Runs when the task leaves the screen, with the destination it covered.
    var onClosed: (AppDestination) -> Void = { _ in }
    /// The Review the run came from; Try Again asks in the same way.
    private(set) var confirmed: UpdateReview?
    /// What the user did with the rows Pare hands over; dropped with the task.
    @Published var handoff = UpdateHandoffState()
    let tools: UpdateHandoffTools

    init(homebrew: HomebrewManagerViewModel, tools: UpdateHandoffTools = .live) {
        self.homebrew = homebrew
        self.tools = tools
        homebrew.updateReview = { [weak self] in self?.review.map(UpdateTaskText.status(review:)) }
        homebrew.onUpgradeRequest = { [weak self] in self?.open($0) ?? false }
    }

    /// The upgrade on the task screen, in Progress or Result.
    var run: BrewTaskRun? {
        guard let run = homebrew.taskRun, run.taskKind == .appUpdates, BrewRunText.phase(of: homebrew.operationState) != nil else {
            return nil
        }
        return run
    }

    /// Built from the sent values: `@Published` sends before the property changes.
    var taskStatus: AnyPublisher<TaskStatus?, Never> {
        $review.combineLatest(homebrew.$taskRun, homebrew.$operationState)
            .map { UpdateTaskText.status(review: $0, run: $1, state: $2) }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    var shownStatus: TaskStatus? {
        UpdateTaskText.status(review: review, run: homebrew.taskRun, state: homebrew.operationState)
    }

    // MARK: - Review

    /// False when another update task holds the screen or the plan has no row; Homebrew has refused the rest.
    func open(_ request: UpgradeRequest) -> Bool {
        guard review == nil, homebrew.taskRun == nil, !request.plan.items.isEmpty else { return false }
        // An equal value is not assigned again, so nothing redraws for it.
        if handoff != UpdateHandoffState() { handoff = UpdateHandoffState() }
        review = marked(UpdateReview(request))
        return true
    }

    func toggle(_ id: String) {
        guard let current = review else { return }
        review = current.toggling(id)
    }

    /// Checks the rows against the list on screen: a package that is gone or pinned leaves the Review.
    func refreshReview() {
        guard let current = review else { return }
        review = marked(checked(current))
    }

    private func checked(_ review: UpdateReview) -> UpdateReview {
        let listed = Set(review.plan.homebrewItems.compactMap(\.target))
        let packages = homebrew.outdated.filter { listed.contains($0.target) }
        return review.limited(to: homebrew.updatePlan(for: packages, apps: review.plan.items.compactMap(\.app)))
    }

    private func marked(_ review: UpdateReview) -> UpdateReview {
        var next = review
        next.openCasks = homebrew.openCasks(among: review.caskTokens, extraPaths: review.appPaths)
        return next
    }

    /// Starts the run, unless the list changed under the Review: then the Review shows what is left and waits again.
    func confirm() {
        guard let current = review else { return }
        let now = checked(current)
        guard now.plan.items.map(\.id) == current.plan.items.map(\.id), now.steps == current.steps,
              now.passwordStep == current.passwordStep else { return review = marked(now) }
        let text = UpdateReviewText(now)
        guard text.canConfirm else { return }
        let run = BrewTaskRun(
            kind: .upgrade, runningTitle: text.runningTitle, targets: text.steps.flatMap(\.targets), names: text.names,
            destination: now.destination, held: now.passwordStep?.targets ?? []
        )
        // The Review leaves only once the run has started; a refused start keeps it, with its waiting line.
        guard homebrew.startUpgrade(run, steps: text.steps, appPaths: now.runAppPaths) else { return }
        confirmed = now
        review = nil
    }

    // MARK: - Run

    func stop() { homebrew.stopOperation() }

    /// Failures a new try can change.
    var retryTargets: [BrewTarget] {
        guard let run, !homebrew.isOperationRunning else { return [] }
        return BrewRunText.retryTargets(run: run, needingPassword: homebrew.passwordTargets)
    }

    /// Closes the Result and opens a new Review for what failed; nothing runs before the user confirms again.
    func tryAgain() {
        let targets = Set(retryTargets)
        guard !targets.isEmpty, let run else { return }
        let (destination, last) = (run.destination, confirmed)
        // Read before the Result closes; their command moves to the new Review.
        let forTerminal = homebrew.passwordTargets
        homebrew.dismissOperation()
        confirmed = nil
        let packages = BrewBulkPlanning.upgradeablePackages(from: homebrew.outdated).filter {
            targets.contains($0.target) || forTerminal.contains($0.target)
        }
        let retry = homebrew.updatePlan(for: packages, apps: last?.plan.items.compactMap(\.app) ?? [])
            .needingPassword(forTerminal)
        // What is still the user's to finish comes along, with what was already said about it.
        let (plan, said) = (UpdatePlan(items: retry.items + (last?.plan.handoffItems ?? [])), handoff)
        let opened = open(UpgradeRequest(
            destination: destination, plan: plan, ticked: Set(retry.items.map(\.id)), commands: last?.commands ?? .perPackage,
            appPaths: last?.appPaths ?? [:], iconPaths: last?.iconPaths ?? [:]
        ))
        if opened { handoff = said } else { onClosed(destination) }
    }

    #if DEBUG
    /// Canned hand-over state for the snapshot renderer; `confirmed` is the Review a canned run came from.
    func applySnapshotHandoffs(_ state: UpdateHandoffState, confirmed: UpdateReview? = nil) {
        handoff = state
        if let confirmed { self.confirmed = confirmed }
    }
    #endif

    /// Cancel in Review, Done in Result; a run in Progress stays.
    func leaveTask() {
        let destination: AppDestination
        if let review {
            destination = review.destination
            self.review = nil
        } else if let run, !homebrew.isOperationRunning {
            destination = run.destination
            homebrew.dismissOperation()
            confirmed = nil
        } else {
            return
        }
        // An equal value is not assigned again, so nothing redraws for it.
        if handoff != UpdateHandoffState() { handoff = UpdateHandoffState() }
        // A reload that waited for the task runs now.
        if homebrew.needsReload { homebrew.loadIfNeeded() }
        onClosed(destination)
    }
}

/// The update task as the shell sees it, and its footers; pure, so each state can be tested.
enum UpdateTaskText {
    static func status(review: UpdateReview) -> TaskStatus {
        TaskStatus(destination: review.destination, kind: .appUpdates, phase: .review, label: UpdateReviewText(review).title)
    }

    /// The Review while it waits, then the run's own phase; nil for a run that is not an upgrade.
    static func status(
        review: UpdateReview?, run: BrewTaskRun?, state: HomebrewManagerViewModel.OperationState
    ) -> TaskStatus? {
        if let review { return status(review: review) }
        guard let run, run.taskKind == .appUpdates else { return nil }
        return BrewRunText.status(run: run, state: state)
    }

    static func reviewHeader(_ text: UpdateReviewText) -> TaskHeaderModel {
        TaskHeaderModel(
            backTitle: text.review.destination.title, title: text.title, facts: text.facts,
            announcement: ([text.title, text.facts] + text.notes + text.warnings).joined(separator: " ")
        )
    }

    /// Not destructive, so the primary keeps Return.
    static func reviewFooter(_ text: UpdateReviewText, waitingFor: String?, confirm: @escaping () -> Void) -> TaskFooterModel {
        TaskFooterModel(
            note: waitingFor.map(TaskBusyText.waiting(for:)),
            // A plan Pare runs nothing of has no primary: its rows carry their own buttons.
            primary: text.runsNothing ? nil : TaskAction(
                title: text.primaryTitle, symbol: UpdateReviewText.symbol,
                isEnabled: text.canConfirm && waitingFor == nil, run: confirm
            ),
            leaveTitle: text.runsNothing ? "Done" : "Cancel",
            warnings: text.warnings
        )
    }

    static func tryAgainTitle(_ count: Int) -> String { "Try Again (\(count))" }

    /// Repairs and password commands as after any Homebrew run, and Try Again when a failure can change.
    static func resultFooter(
        repairs: [CaskRepair], passwordCommands: [String], retryCount: Int, tryAgain: @escaping () -> Void
    ) -> TaskFooterModel {
        var footer = BrewRunText.resultFooter(repairs: repairs, passwordCommands: passwordCommands)
        if retryCount > 0 { footer.secondary = [TaskAction(title: tryAgainTitle(retryCount), run: tryAgain)] }
        return footer
    }
}
