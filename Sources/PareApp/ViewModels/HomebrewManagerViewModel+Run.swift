import Foundation
import PareCore

/// A Homebrew batch on the task screen, from Confirm until Done.
struct BrewTaskRun: Equatable {
    let kind: BrewBatchKind
    /// "Uninstalling Paint from Homebrew": the header of Progress and the busy line of other tasks.
    let runningTitle: String
    let targets: [BrewTarget]
    /// What a row calls its target when that is not the token: an app's name.
    var names: [BrewTarget: String] = [:]
    /// Targets of the command that runs now.
    private(set) var running: Set<BrewTarget> = []
    /// Their command ended; only reading Homebrew again says what it changed.
    private(set) var ended: Set<BrewTarget> = []
    /// Why Pare ran no command for a target.
    private(set) var kept: [BrewTarget: String] = [:]
    /// Nil until Homebrew was read again.
    private(set) var report: BrewBatchReport?

    /// Nil for a batch that has no Review on the task screen.
    init?(_ pending: HomebrewManagerViewModel.PendingConfirmation) {
        guard pending.action.opensReview else { return nil }
        if let adopt = BrewAdoptReviewText(pending) {
            // A target of an adopt is already named after its app.
            self.init(kind: .adopt, runningTitle: adopt.runningTitle, targets: pending.targets)
            return
        }
        guard let text = BrewUninstallReviewText(pending) else { return nil }
        let names = text.casks.map { (BrewTarget(token: $0.id, isFormula: false), $0.name) }
        self.init(
            kind: pending.action.batchKind, runningTitle: text.runningTitle, targets: pending.targets,
            names: Dictionary(names, uniquingKeysWith: { first, _ in first })
        )
    }

    init(kind: BrewBatchKind, runningTitle: String, targets: [BrewTarget], names: [BrewTarget: String] = [:]) {
        (self.kind, self.runningTitle, self.targets, self.names) = (kind, runningTitle, targets, names)
    }

    func starting(_ targets: [BrewTarget]) -> BrewTaskRun {
        var next = self
        next.running = Set(targets)
        return next
    }

    func ending(_ targets: [BrewTarget]) -> BrewTaskRun {
        var next = self
        next.running = running.subtracting(targets)
        next.ended = ended.union(targets.filter { kept[$0] == nil })
        return next
    }

    func keeping(_ targets: [BrewTarget], reason: String) -> BrewTaskRun {
        var next = self
        next.kept = kept.merging(targets.map { ($0, reason) }) { _, new in new }
        return next
    }

    func reporting(_ report: BrewBatchReport) -> BrewTaskRun {
        var next = self
        next.running = []
        next.report = report
        return next
    }
}

// MARK: - A batch that runs on the task screen

extension HomebrewManagerViewModel {
    /// What the start of a run on the task screen waits for: a task in Progress, or work without a screen.
    var taskRunWaitsFor: String? { busyCheck() ?? outsideWorkCheck() }

    /// Review, Progress and Result are one screen, so the Review leaves only once the run has started.
    func startTaskRun(_ pending: PendingConfirmation) {
        guard let run = BrewTaskRun(pending), taskRunWaitsFor == nil else { return }
        taskRun = run
        runBatch(pending)
        // A start refused at the last moment took the run away again; the Review stays and says why.
        guard taskRun != nil else { return }
        pendingConfirmation = nil
    }

    /// Pare ran no command for these targets.
    func keep(_ step: BrewStep, _ reason: String) {
        taskRun = taskRun?.keeping(step.targets, reason: reason)
    }
}
