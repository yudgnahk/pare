import Foundation
import PareCore

// MARK: - One row per target

extension BrewRunText {
    static let appGone = "App already gone. Use Clean up in Casks."
    static let alreadyNewest = "Homebrew has no newer version yet."
    static let notRunByPare = "Needs your password. Not run by Pare."
    static let runBelow = "Needs your password. Run the command below in Terminal."
    static let couldNotDownload = "Could not download. Check your connection, then try again."
    static let stoppedBefore = "Not started. You stopped the run."

    /// `canStop` is false once no further command will start.
    static func items(run: BrewTaskRun, state: State, canStop: Bool) -> [TaskItem] {
        let rows = run.targets.map { item($0, run: run, state: rowState($0, run: run, state: state, canStop: canStop)) }
        let also = (run.report?.alsoDone ?? []).map { item($0, run: run, state: .done(note: "Also \(verb(run.kind))")) }
        // The command is on the Result only, and not while Homebrew may still work.
        let held = run.heldLeft(after: run.report).map { item($0, run: run, state: .kept(reason: run.report == nil ? notRunByPare : runBelow)) }
        return rows + also + held
    }

    private static func item(_ target: BrewTarget, run: BrewTaskRun, state: TaskItem.State) -> TaskItem {
        TaskItem(
            id: "\(target.isFormula ? "formula" : "cask"):\(target.token)", title: run.names[target] ?? target.name,
            symbol: target.isFormula ? "terminal" : "shippingbox", state: state
        )
    }

    private static func rowState(_ target: BrewTarget, run: BrewTaskRun, state: State, canStop: Bool) -> TaskItem.State {
        if case .running = state { return progressState(target, run: run, canStop: canStop) }
        // Without a report Homebrew never stopped, so nothing is known about a command that ran.
        guard let report = run.report else { return run.kept[target].map { .kept(reason: $0) } ?? .ended(note: notChecked) }
        return resultState(target, run: run, report: report)
    }

    /// A command that ended is not "done": only the report says that.
    private static func progressState(_ target: BrewTarget, run: BrewTaskRun, canStop: Bool) -> TaskItem.State {
        if let reason = run.kept[target] { return .kept(reason: reason) }
        if run.running.contains(target) { return runningState(target, run: run) }
        if run.ended.contains(target) { return .ended(note: commandEnded) }
        return canStop ? .waiting : .kept(reason: notStarted)
    }

    /// One command can name many packages; brew's output hints at the one it works on.
    private static func runningState(_ target: BrewTarget, run: BrewTaskRun) -> TaskItem.State {
        let named = run.hinted.filter(run.running.contains)
        if named.isEmpty || named.last == target { return .running(fraction: nil, note: run.kind == .upgrade ? upgrading : nil) }
        return named.contains(target) ? .ended(note: movedOn) : .waiting
    }

    private static func resultState(_ target: BrewTarget, run: BrewTaskRun, report: BrewBatchReport) -> TaskItem.State {
        let verb = verb(run.kind)
        if report.done.contains(target) {
            return report.isVerified ? .done(note: verb.prefix(1).uppercased() + verb.dropFirst()) : .ended(note: unverified)
        }
        if !target.isFormula, let repair = report.repairs.first(where: { $0.token == target.token }) {
            return .failed(reason: repair.text, canRetry: false)
        }
        if report.goneBefore.contains(target) { return .kept(reason: appGone) }
        if report.alreadyNewest.contains(target) { return .kept(reason: alreadyNewest) }
        if let reason = run.kept[target] { return .kept(reason: reason) }
        if !run.ended.contains(target) { return .kept(reason: report.wasStopped ? stoppedBefore : notStarted) }
        return .failed(reason: failure(target, run: run, report: report), canRetry: false)
    }

    /// Only what brew's output says about this package by name; else the log has to be read.
    private static func failure(_ target: BrewTarget, run: BrewTaskRun, report: BrewBatchReport) -> String {
        let reason = run.kind == .upgrade ? run.failures[target] : nil
        if reason == .needsPassword { return runBelow }
        // Stopping also cuts a download short, and that is not the connection.
        if report.wasStopped { return "Not \(verb(run.kind)). Homebrew was stopped." }
        return reason == .downloadFailed ? couldNotDownload : "Not \(verb(run.kind)). The log says why."
    }

    private static func verb(_ kind: BrewBatchKind) -> String {
        switch kind {
        case .uninstall: return "uninstalled"
        case .upgrade: return "upgraded"
        case .adopt: return "adopted"
        }
    }
}
