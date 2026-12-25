import Foundation
import PareCore

/// `brew cleanup` on the task screen, from the click on its button until Done.
struct BrewCleanupTask: Equatable {
    enum Step: Equatable {
        case previewing
        case ready(BrewCleanupPreview)
        case nothingToClean
        /// The preview or the run failed; the sentence says which.
        case failed(String)
        case running
        case finished(freedBytes: Int64)
        case stopped
        /// Homebrew had not ended in time after Stop, a failure or the time limit.
        case stillRunning
    }

    private(set) var step: Step = .previewing
    /// False while the Review asks; nothing was deleted before.
    private(set) var isStarted = false
    /// The footer asks its question; only a click on its button starts the run.
    private(set) var isConfirmArmed = false
    private(set) var isStopping = false
    /// The run found more to delete than the user had seen, so nothing ran and the Review shows the new list.
    private(set) var hasChangedList = false

    var phase: TaskPhase {
        guard isStarted else { return .review }
        return step == .running ? .progress : .result
    }

    /// The list the Review shows; nil while it is asked for, empty or unread.
    var preview: BrewCleanupPreview? {
        guard !isStarted, case .ready(let preview) = step else { return nil }
        return preview
    }

    /// Every new answer of a preview closes the question: it was asked about another list.
    func showing(_ step: Step) -> BrewCleanupTask {
        var next = self
        next.step = step
        next.isConfirmArmed = false
        next.hasChangedList = false
        return next
    }

    /// Arms only over a list that is on screen.
    func armed(_ isArmed: Bool) -> BrewCleanupTask {
        var next = self
        next.isConfirmArmed = isArmed && preview != nil
        return next
    }

    func started() -> BrewCleanupTask {
        var next = showing(.running)
        next.isStarted = true
        return next
    }

    func backToReview(with preview: BrewCleanupPreview) -> BrewCleanupTask {
        var next = showing(.ready(preview))
        next.isStarted = false
        next.isStopping = false
        next.hasChangedList = true
        return next
    }

    func stopping() -> BrewCleanupTask {
        var next = self
        next.isStopping = phase == .progress
        return next
    }

    func ended(_ step: Step) -> BrewCleanupTask {
        var next = showing(step)
        next.isStopping = false
        return next
    }
}

/// Words of `brew cleanup` on the task screen; pure, so each state can be tested.
enum BrewCleanupText {
    typealias Step = BrewCleanupTask.Step

    static let title = "Old Versions & Downloads"
    static let facts = "brew cleanup removes outdated versions and old cached downloads."
    static let asking = "Asking Homebrew what it would remove…"
    static let nothing = "Homebrew has nothing to clean up."
    static let listTitle = "Homebrew would remove"
    static let primaryTitle = "Clean Up with Homebrew"
    static let primarySymbol = "sparkles"
    static let confirmTitle = "Clean Up"
    static let listChanged = "The list changed after you confirmed. Nothing was deleted. Look at it again."
    static let notViaTrash = "Not via the Trash."
    /// The busy line of other tasks: "Waiting for “Homebrew cleanup”."
    static let runningLabel = "Homebrew cleanup"
    static let runningTitle = "Cleaning Up with Homebrew"
    static let finishedTitle = "Homebrew cleanup finished"
    static let stoppedTitle = "Stopped"
    static let stoppedLabel = "Homebrew cleanup stopped"
    static let stopped = "What Homebrew already removed is gone; the rest is untouched."
    static let failedTitle = "Operation Failed"
    static let failedLabel = "Homebrew cleanup failed"
    static let stillRunning = BrewRunText.mayStillWork
    /// Every SF Symbol this type names; a test checks that each one exists.
    static let symbols = [primarySymbol]

    static func previewFailed(_ error: Error) -> String { "Could not preview Homebrew cleanup: \(error.localizedDescription)" }
    static func runFailed(_ error: Error) -> String { "Homebrew cleanup failed: \(error.localizedDescription)" }
    static func size(_ bytes: Int64) -> String { ScanReportPresenter.formatBytes(bytes) }
    static func total(_ preview: BrewCleanupPreview) -> String { "Total: about \(size(preview.totalBytes))" }
    static func freed(_ bytes: Int64) -> String { "About \(size(bytes)) freed." }

    /// What the armed footer asks.
    static func question(_ preview: BrewCleanupPreview) -> String {
        let count = preview.items.count
        return "Deletes \(count == 1 ? "1 item" : "\(count) items") (~\(size(preview.totalBytes))). \(notViaTrash)"
    }

    /// How a run that threw ended, once Homebrew has exited.
    static func end(of error: Error) -> Step {
        error is CancellationError ? .stopped : .failed(runFailed(error))
    }

    // MARK: - Status

    static func status(_ task: BrewCleanupTask?) -> TaskStatus? {
        guard let task else { return nil }
        var status = TaskStatus(destination: .homebrew, kind: .brewCleanup, phase: task.phase, label: label(task))
        status.hasProblems = task.phase == .result && hasProblems(task.step)
        return status
    }

    private static func hasProblems(_ step: Step) -> Bool {
        switch step {
        case .failed, .stopped, .stillRunning: return true
        case .previewing, .ready, .nothingToClean, .running, .finished: return false
        }
    }

    /// For the sidebar and a refused request, where "Stopped" alone would not say what stopped.
    private static func label(_ task: BrewCleanupTask) -> String {
        switch task.phase {
        case .review: return title
        case .progress: return runningLabel
        case .result:
            switch task.step {
            case .finished: return finishedTitle
            case .stopped: return stoppedLabel
            case .stillRunning: return BrewRunText.stillRunningTitle
            case .failed: return failedLabel
            case .previewing, .ready, .nothingToClean, .running: return title
            }
        }
    }

    // MARK: - Header, content and footer

    static func title(_ task: BrewCleanupTask) -> String {
        switch task.phase {
        case .review: return title
        case .progress: return runningTitle
        case .result:
            switch task.step {
            case .finished: return finishedTitle
            case .stopped: return stoppedTitle
            case .stillRunning: return BrewRunText.stillRunningTitle
            case .failed: return failedTitle
            case .previewing, .ready, .nothingToClean, .running: return title
            }
        }
    }

    /// The line under the title; a failure is too long for it and goes into the content.
    static func facts(_ task: BrewCleanupTask) -> String? {
        switch task.phase {
        case .review: return facts
        case .progress: return task.isStopping ? BrewRunText.stopping : BrewRunText.working
        case .result:
            switch task.step {
            case .finished(let bytes): return freed(bytes)
            case .stopped: return stopped
            case .stillRunning: return stillRunning
            case .previewing, .ready, .nothingToClean, .running, .failed: return nil
            }
        }
    }

    /// The one sentence of a state without a list; a failure in full.
    static func message(_ task: BrewCleanupTask) -> String? {
        switch task.step {
        case .previewing: return asking
        case .nothingToClean: return nothing
        case .failed(let text): return text
        case .stillRunning: return BrewRunText.othersWait + "\n" + BrewRunText.neverEnds
        case .ready, .running, .finished, .stopped: return nil
        }
    }

    static func header(_ task: BrewCleanupTask) -> TaskHeaderModel {
        let said = task.hasChangedList ? listChanged : task.preview.map(total) ?? message(task)
        return TaskHeaderModel(
            backTitle: AppDestination.homebrew.title, title: title(task), facts: facts(task),
            announcement: [title(task), facts(task), said].compactMap { $0 }.joined(separator: " ")
        )
    }

    /// Destructive, so no Return; the click only opens the question, whose Cancel has Return.
    static func reviewFooter(
        _ task: BrewCleanupTask, waitingFor: String?, arm: @escaping (Bool) -> Void, confirm: @escaping () -> Void
    ) -> TaskFooterModel {
        guard let preview = task.preview else {
            return TaskFooterModel(leaveTitle: task.step == .nothingToClean ? "Done" : "Cancel")
        }
        return TaskFooterModel(
            note: waitingFor.map(TaskBusyText.waiting(for:)),
            primary: TaskAction(
                title: primaryTitle, symbol: primarySymbol, isDestructive: true, isEnabled: waitingFor == nil
            ) { arm(true) },
            warnings: task.hasChangedList ? [listChanged] : [],
            confirm: TaskConfirm(
                question: question(preview), confirmTitle: confirmTitle,
                isArmed: task.isConfirmArmed && waitingFor == nil, setArmed: arm, run: confirm
            )
        )
    }

    /// Stop stays in place and switches off once it was clicked.
    static func progressFooter(_ task: BrewCleanupTask, stop: @escaping () -> Void) -> TaskFooterModel {
        TaskFooterModel(
            note: task.isStopping ? BrewRunText.stopping : nil,
            secondary: [TaskAction(title: "Stop", isEnabled: !task.isStopping, run: stop)]
        )
    }
}
