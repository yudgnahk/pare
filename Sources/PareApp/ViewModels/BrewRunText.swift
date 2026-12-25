import Foundation
import PareCore

/// Progress and Result of a Homebrew batch on the task screen; pure, so each state can be tested.
enum BrewRunText {
    typealias State = HomebrewManagerViewModel.OperationState

    static let stopping = "Stopping…"
    static let checking = "Checking the result…"
    static let working = "Homebrew is working…"
    static let installedAgain = "Its app is installed again."
    static let changed = "It changed after you confirmed."
    static let notStarted = "Not started."
    static let commandEnded = "Command ended. Not checked yet."
    static let notChecked = "Not checked. Homebrew may still be working."
    static let unverified = "Homebrew reported no error. Pare could not check."
    static let completed = "Operation Completed"
    static let stillRunningTitle = "Homebrew has not stopped yet"
    static let mayStillWork = "It may still be working."
    static let othersWait = "Other work waits until it ends."
    static let neverEnds = "If it never ends, quit Pare and open it again."
    static let stillRunningSummary = [stillRunningTitle + ".", mayStillWork, othersWait, neverEnds]
    static let repairSuffix = " Run this in Terminal:"
    static let passwordTitle = "Needs your password: run this in Terminal"
    static let upgrading = "Upgrading"
    static let movedOn = "Homebrew moved on. Not checked yet."

    static func isOpen(_ app: String) -> String { "\(app) is open. Quit \(app) first." }
    static func cannotCheckOpen(_ apps: [String]) -> String {
        "Pare could not check whether \(apps.joined(separator: ", ")) \(apps.count == 1 ? "is" : "are") open."
    }

    // MARK: - Status

    static func phase(of state: State) -> TaskPhase? {
        switch state {
        case .idle: return nil
        case .running: return .progress
        case .succeeded, .partiallySucceeded, .stopped, .failed: return .result
        }
    }

    static func status(run: BrewTaskRun, state: State) -> TaskStatus? {
        guard let phase = phase(of: state) else { return nil }
        var status = TaskStatus(
            destination: run.destination, kind: run.taskKind, phase: phase,
            label: phase == .progress ? run.runningTitle : isSuccess(state) ? successTitle(run) : resultLabel(run)
        )
        if phase == .progress { status.fraction = fraction(run) }
        status.hasProblems = phase == .result && !isSuccess(state)
        status.needsFollowUp = phase == .result && run.needsTerminal
        return status
    }

    static func isSuccess(_ state: State) -> Bool {
        if case .succeeded = state { return true }
        return false
    }

    /// "Uninstalled 2 of 3": the first fact without its full stop, for the sidebar and a refused request.
    private static func resultLabel(_ run: BrewTaskRun) -> String {
        guard let headline = run.report?.lines.first else { return stillRunningTitle }
        return headline.hasSuffix(".") ? String(headline.dropLast()) : headline
    }

    /// "Uninstalled VLC", "Adopted 3 apps": the headline in the words of the Review.
    private static func successTitle(_ run: BrewTaskRun) -> String {
        let headline = resultLabel(run)
        guard run.targets.count == 1, let target = run.targets.first else {
            return headline.hasSuffix(" \(run.targets.count)") ? "\(headline) \(noun(run))" : headline
        }
        guard let name = run.names[target], headline.hasSuffix(" \(target.name)") else { return headline }
        return headline.dropLast(target.name.count) + name
    }

    private static func noun(_ run: BrewTaskRun) -> String {
        if run.kind == .adopt { return "apps" }
        if run.targets.allSatisfy(\.isFormula) { return "formulae" }
        return run.targets.contains(where: \.isFormula) ? "packages" : "casks"
    }

    private static func settled(_ run: BrewTaskRun) -> Int {
        run.targets.filter { run.ended.contains($0) || run.kept[$0] != nil }.count
    }

    private static func fraction(_ run: BrewTaskRun) -> Double? {
        guard run.targets.count > 1 else { return nil }
        return Double(settled(run)) / Double(run.targets.count)
    }

    // MARK: - Header and footer

    /// `summary` is what the operation reported, one fact per line; the header shows the first.
    static func header(run: BrewTaskRun, state: State, summary: [String]) -> TaskHeaderModel {
        let title = title(run: run, state: state)
        let facts = facts(run: run, state: state, summary: summary)
        return TaskHeaderModel(
            backTitle: run.destination.title, title: title, facts: facts.isEmpty ? nil : facts,
            announcement: ([title] + (phase(of: state) == .result ? shownLines(run: run, state: state, summary: summary) : [facts]))
                .joined(separator: " ")
        )
    }

    static func title(run: BrewTaskRun, state: State) -> String {
        switch state {
        case .idle, .running: return run.runningTitle
        // A run that did everything says what it did; the same line is then not repeated under it.
        case .succeeded: return run.report == nil ? completed : successTitle(run)
        case .partiallySucceeded: return "Completed with Errors"
        case .stopped: return run.report == nil ? stillRunningTitle : "Stopped"
        case .failed: return "Operation Failed"
        }
    }

    /// Every fact of a Result, without the one the title already says.
    static func shownLines(run: BrewTaskRun, state: State, summary: [String]) -> [String] {
        if case .failed(let message) = state, summary.isEmpty { return [message] }
        let said = isSuccess(state) ? resultLabel(run) : title(run: run, state: state)
        return summary.filter { $0 != said + "." }
    }

    private static func facts(run: BrewTaskRun, state: State, summary: [String]) -> String {
        guard case .running(let label) = state else {
            return shownLines(run: run, state: state, summary: summary).first ?? ""
        }
        let step = [stopping, checking].contains(label) ? label : working
        guard run.targets.count > 1 else { return step }
        return "\(min(settled(run) + 1, run.targets.count)) of \(run.targets.count) · \(step)"
    }

    /// Stop stays in place and switches off once stopping has begun or only the check is left.
    static func progressFooter(state: State, canStop: Bool, stop: @escaping () -> Void) -> TaskFooterModel {
        var note: String?
        if case .running(let label) = state, [stopping, checking].contains(label) { note = label }
        return TaskFooterModel(note: note, secondary: [TaskAction(title: "Stop", isEnabled: canStop, run: stop)])
    }

    /// Failed upgrades a new try can change: not a broken cask, not one without a newer version, not one that needs a password.
    static func retryTargets(run: BrewTaskRun, needingPassword: Set<BrewTarget>) -> [BrewTarget] {
        // Without a read of Homebrew the list on screen is old, and a new Review would be built from it.
        guard run.kind == .upgrade, let report = run.report, report.isVerified else { return [] }
        let broken = Set(report.repairs.map(\.token) + report.goneBefore.map(\.token))
        return report.notDone.filter { target in
            (target.isFormula || !broken.contains(target.token))
                && !report.alreadyNewest.contains(target) && !needingPassword.contains(target)
        }
    }

    static func resultFooter(repairs: [CaskRepair], passwordCommands: [String]) -> TaskFooterModel {
        let repair = repairs.isEmpty ? nil : TaskCommand(
            title: repairs.map(\.text).joined(separator: " ") + repairSuffix,
            commands: [CaskRepair.command(for: repairs.map(\.token))]
        )
        let password = passwordCommands.isEmpty ? nil : TaskCommand(title: passwordTitle, commands: passwordCommands)
        return TaskFooterModel(commands: [repair, password].compactMap { $0 })
    }
}
