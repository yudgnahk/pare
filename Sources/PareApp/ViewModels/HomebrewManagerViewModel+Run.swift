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
    /// Whose content area the run covers; an upgrade asked for in Apps stays there.
    var destination: AppDestination = .homebrew
    /// Casks the Review left to Terminal; Pare runs nothing for them, and their rows say so.
    var held: [BrewTarget] = []
    /// Targets brew's output named, oldest first; a hint for the spinner, never a result.
    private(set) var hinted: [BrewTarget] = []
    /// Targets of the command that runs now.
    private(set) var running: Set<BrewTarget> = []
    /// Their command ended; only reading Homebrew again says what it changed.
    private(set) var ended: Set<BrewTarget> = []
    /// Why Pare ran no command for a target.
    private(set) var kept: [BrewTarget: String] = [:]
    /// Nil until Homebrew was read again.
    private(set) var report: BrewBatchReport?
    /// Why brew's output says a target failed; no entry when it does not say.
    private(set) var failures: [BrewTarget: BrewFailureReason] = [:]
    /// The Result has commands for the user: a cask to repair, or one that needs a password.
    private(set) var needsTerminal = false

    /// Every upgrade is the update task's; uninstall and adopt are Homebrew's own.
    var taskKind: TaskKind { kind == .upgrade ? .appUpdates : .brewBatch }

    /// Nil for an upgrade: the update screen builds its own run.
    init?(_ pending: HomebrewManagerViewModel.PendingConfirmation) {
        guard pending.action != .upgradePackages else { return nil }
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

    init(
        kind: BrewBatchKind, runningTitle: String, targets: [BrewTarget], names: [BrewTarget: String] = [:],
        destination: AppDestination = .homebrew, held: [BrewTarget] = []
    ) {
        (self.kind, self.runningTitle, self.targets, self.names) = (kind, runningTitle, targets, names)
        (self.destination, self.held) = (destination, held)
    }

    func hinting(_ target: BrewTarget) -> BrewTaskRun {
        guard hinted.last != target else { return self }
        var next = self
        next.hinted = hinted.filter { $0 != target } + [target]
        return next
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

    /// The held casks that still wait; Homebrew can have upgraded one along with another package.
    func heldLeft(after report: BrewBatchReport?) -> [BrewTarget] {
        held.filter { report?.alsoDone.contains($0) != true }
    }

    /// Commands for Terminal: the steps cut down to what failed for want of the password, then what the Review held back.
    func passwordSteps(_ steps: [BrewStep], after report: BrewBatchReport) -> [BrewStep] {
        // Upgrading a cask again fails while its app is missing.
        let broken = Set(report.repairs.map(\.token) + report.goneBefore.map(\.token))
        let failed = report.notDone.filter { failures[$0] == .needsPassword && ($0.isFormula || !broken.contains($0.token)) }
        return steps.compactMap { $0.limited(to: Set(failed)) }
            + [BrewBulkPlanning.passwordStep(for: heldLeft(after: report))].compactMap { $0 }
    }

    func failing(_ reasons: [BrewTarget: BrewFailureReason]) -> BrewTaskRun {
        var next = self
        next.failures = failures.merging(reasons) { _, new in new }
        return next
    }

    func reporting(_ report: BrewBatchReport, needsPassword: Bool = false) -> BrewTaskRun {
        var next = self
        next.running = []
        next.report = report
        next.needsTerminal = needsPassword || !report.repairs.isEmpty || !heldLeft(after: report).isEmpty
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

    /// Runs the upgrade the update screen confirmed; false when it has to wait or the list changed, and then nothing ran.
    func startUpgrade(_ run: BrewTaskRun, steps: [BrewStep], appPaths: [String: String]) -> Bool {
        guard run.kind == .upgrade, !steps.isEmpty, pendingConfirmation == nil, !hasTaskRun, leaving == nil, cleanup == nil,
              !isOperationRunning, !isUpdatingList, taskRunWaitsFor == nil else { return false }
        // Never upgrade what the list does not offer, or what would stop halfway at the password.
        let offered = Set(BrewBulkPlanning.upgradeablePackages(from: outdated).filter { !$0.needsPassword }.map(\.target))
        guard steps.flatMap(\.targets).allSatisfy(offered.contains) else { return false }
        taskRun = run
        runBatch(PendingConfirmation(action: .upgradePackages, steps: steps, appPaths: appPaths))
        // A start refused at the last moment took the run away again.
        return taskRun != nil
    }

    /// Keeps what brew's output says about each target of a step; only an upgrade names its packages one by one.
    func noteFailures(in lines: [String], of step: BrewStep, kind: BrewBatchKind) {
        if kind == .upgrade {
            taskRun = taskRun?.failing(BrewFailureLog.reasons(in: lines, for: step))
        } else if lines.contains(where: BrewPasswordFailure.isShown) {
            taskRun = taskRun?.failing(Dictionary(step.targets.map { ($0, .needsPassword) }) { first, _ in first })
        }
    }

    /// Pare ran no command for these targets.
    func keep(_ step: BrewStep, _ reason: String) {
        taskRun = taskRun?.keeping(step.targets, reason: reason)
    }
}
