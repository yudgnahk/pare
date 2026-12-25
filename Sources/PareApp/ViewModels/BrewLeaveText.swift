import Foundation
import PareCore

/// A leave on the task screen, from the click on the cask's row until Done.
struct BrewLeaveTask {
    let cask: BrewCask
    /// "Quit the app if it is running"; starts unticked.
    var quitsApp = false
    /// False while the Review asks.
    private(set) var isStarted = false
    /// Copies of the app Pare still holds after the run; one can be the only copy.
    private(set) var keptCopies: [URL] = []

    init(cask: BrewCask) { self.cask = cask }

    func started() -> BrewLeaveTask {
        var next = self
        next.isStarted = true
        return next
    }

    func keeping(_ copies: [URL]) -> BrewLeaveTask {
        var next = self
        next.keptCopies = copies
        return next
    }
}

/// Words of Leave Homebrew on the task screen; pure, so each state can be tested.
enum BrewLeaveText {
    typealias State = HomebrewManagerViewModel.OperationState

    static let keeps = "Keeps the app and its data."
    static let stopsUpgrades = "Homebrew stops upgrading it."
    static let quitTick = "Quit the app if it is running"
    static let primaryTitle = "Leave Homebrew"
    static let facts = "The app stays · Homebrew stops upgrading it"
    static let staysLine = "The app stays."
    static let stopped = "Stopped. The app stays installed."
    static let stoppedTitle = "Stopped"
    static let failedTitle = "Operation Failed"
    static let showInFinder = "Show in Finder"
    static let cancel = "Cancel"
    static let forceQuit = "Force Quit"
    static let primarySymbol = "rectangle.portrait.and.arrow.right"
    static let finderSymbol = "folder"
    /// Every SF Symbol this type names; a test checks that each one exists.
    static let symbols = [primarySymbol, finderSymbol]

    static func reviewTitle(_ cask: BrewCask) -> String { "Leave Homebrew: \(cask.token)" }
    static func runningTitle(_ cask: BrewCask) -> String { "Leaving Homebrew: \(cask.token)" }
    static func leftTitle(_ token: String) -> String { "\(token) left Homebrew" }
    /// What a leave that worked reports: the title and the line under it.
    static func left(_ token: String) -> String { "\(leftTitle(token)). \(staysLine)" }

    // MARK: - Review

    /// Every line of the Review, in order; the last one only for a cask with steps of its own.
    static func reviewLines(for cask: BrewCask) -> [String] {
        [keeps, stopsUpgrades] + [sideEffect(of: cask)].compactMap { $0 }
    }

    /// Leaving runs `brew uninstall`, which also follows the cask's own steps; nil when it has none.
    static func sideEffect(of cask: BrewCask) -> String? {
        let removesItems = cask.removesLaunchItems || cask.removesLoginItems
        switch (!cask.closedAppIDs.isEmpty, removesItems) {
        case (true, true): return "Homebrew may quit open apps, and removes background items."
        case (true, false): return "Homebrew may quit open apps."
        case (false, true): return "Homebrew removes the app's background items."
        case (false, false): return nil
        }
    }

    /// Never on Return: with the box ticked it would quit an app.
    static func reviewFooter(waitingFor: String?, confirm: @escaping () -> Void) -> TaskFooterModel {
        TaskFooterModel(
            note: waitingFor.map(TaskBusyText.waiting(for:)),
            primary: TaskAction(
                title: primaryTitle, symbol: primarySymbol, needsClick: true, isEnabled: waitingFor == nil, run: confirm
            )
        )
    }

    // MARK: - Status

    static func phase(of leaving: BrewLeaveTask, state: State) -> TaskPhase? {
        leaving.isStarted ? BrewRunText.phase(of: state) : .review
    }

    static func status(leaving: BrewLeaveTask?, state: State, asksForceQuit: Bool) -> TaskStatus? {
        guard let leaving, let phase = phase(of: leaving, state: state) else { return nil }
        var status = TaskStatus(
            destination: .homebrew, kind: .leaveHomebrew, phase: phase, label: label(leaving, phase: phase, state: state)
        )
        status.needsAnswer = phase == .progress && asksForceQuit
        // The copy can be all that is left of the app.
        status.needsFollowUp = phase == .result && !leaving.keptCopies.isEmpty
        status.hasProblems = phase == .result && (!BrewRunText.isSuccess(state) || !leaving.keptCopies.isEmpty)
        return status
    }

    /// For the sidebar and a refused request, where "Stopped" alone would not say what stopped.
    private static func label(_ leaving: BrewLeaveTask, phase: TaskPhase, state: State) -> String {
        switch phase {
        case .review: return reviewTitle(leaving.cask)
        case .progress: return runningTitle(leaving.cask)
        case .result:
            if BrewRunText.isSuccess(state) { return leftTitle(leaving.cask.token) }
            if case .stopped = state { return "Stopped leaving Homebrew: \(leaving.cask.token)" }
            return "Could not leave Homebrew: \(leaving.cask.token)"
        }
    }

    // MARK: - Progress and Result

    static func title(_ leaving: BrewLeaveTask, state: State) -> String {
        guard leaving.isStarted else { return reviewTitle(leaving.cask) }
        switch state {
        case .idle, .running: return runningTitle(leaving.cask)
        case .succeeded: return leftTitle(leaving.cask.token)
        case .stopped: return stoppedTitle
        case .partiallySucceeded, .failed: return failedTitle
        }
    }

    /// The line under the title; a failure is too long for it and goes into the content.
    static func facts(_ leaving: BrewLeaveTask, state: State, summary: [String]) -> String? {
        guard leaving.isStarted else { return facts }
        switch state {
        case .idle, .running: return facts
        case .succeeded: return staysLine
        case .stopped:
            guard let line = summary.first else { return nil }
            let prefix = stoppedTitle + ". "
            return line.hasPrefix(prefix) ? String(line.dropFirst(prefix.count)) : line
        case .partiallySucceeded, .failed: return nil
        }
    }

    /// Why it failed, in full, then what to do with a copy Pare still holds.
    static func resultLines(_ leaving: BrewLeaveTask, state: State, summary: [String]) -> [String] {
        var lines: [String] = []
        switch state {
        case .failed(let message): lines = summary.isEmpty ? [message] : summary
        case .partiallySucceeded: lines = summary
        case .idle, .running, .succeeded, .stopped: break
        }
        return leaving.keptCopies.isEmpty ? lines : lines + [StrandedAppNotice.detail]
    }

    /// "Pare still has a copy of Tidepool.app."; nil when the staging folder is empty again.
    static func keptCopyLine(_ copies: [URL]) -> String? {
        copies.isEmpty ? nil : StrandedAppNotice.title(for: copies) + "."
    }

    static func header(_ leaving: BrewLeaveTask, state: State, summary: [String]) -> TaskHeaderModel {
        let title = title(leaving, state: state)
        let facts = facts(leaving, state: state, summary: summary)
        let isResult = phase(of: leaving, state: state) == .result
        let said = isResult ? resultLines(leaving, state: state, summary: summary) + [keptCopyLine(leaving.keptCopies)] : []
        return TaskHeaderModel(
            backTitle: AppDestination.homebrew.title, title: title, facts: facts,
            announcement: ([title, facts] + said).compactMap { $0 }.joined(separator: " ")
        )
    }

    /// The kept-copy line sits above the buttons, where it wraps and never scrolls away.
    static func resultFooter(_ leaving: BrewLeaveTask, show: @escaping ([URL]) -> Void) -> TaskFooterModel {
        let copies = leaving.keptCopies
        guard let line = keptCopyLine(copies) else { return TaskFooterModel() }
        return TaskFooterModel(
            secondary: [TaskAction(title: showInFinder, symbol: finderSymbol) { show(copies) }], warnings: [line]
        )
    }

    /// Cancel is the safe answer, so it gets Esc and Return; losing unsaved work needs a click.
    static func question(_ question: ForceQuitQuestion, answer: @escaping (Bool) -> Void) -> InlineQuestion {
        InlineQuestion(
            id: question.id, title: question.title, detail: question.message,
            safe: TaskAction(title: cancel) { answer(false) },
            risky: TaskAction(title: forceQuit, isDestructive: true) { answer(true) }
        )
    }
}
