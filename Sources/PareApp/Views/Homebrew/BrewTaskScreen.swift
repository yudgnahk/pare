import AppKit
import SwiftUI

/// A Homebrew batch on the task frame: Review, the run with its log, then what Homebrew really changed.
struct BrewTaskScreen: View {
    @ObservedObject var viewModel: HomebrewManagerViewModel
    /// Observed so the waiting line comes and goes with the work it names.
    @ObservedObject var tasks: TaskCenter
    /// Casks of a batch whose groups show from the start.
    var initiallyOpen: Set<String> = []
    var startsWithLogOpen = false

    @State private var isLogOpen = false
    /// Log lines already searched for a failure.
    @State private var checkedLines = 0

    private enum Stage {
        case review(HomebrewManagerViewModel.PendingConfirmation, BrewUninstallReviewText)
        case adopt(BrewAdoptReviewText)
        case run(BrewTaskRun, TaskPhase)

        var phase: TaskPhase {
            switch self {
            case .review, .adopt: return .review
            case .run(_, let phase): return phase
            }
        }
    }

    /// The Review stays until the run has really started.
    private var stage: Stage? {
        if let pending = viewModel.pendingConfirmation, let text = BrewUninstallReviewText(pending) { return .review(pending, text) }
        if let text = viewModel.pendingConfirmation.flatMap({ BrewAdoptReviewText($0) }) { return .adopt(text) }
        guard let run = viewModel.taskRun, let phase = BrewRunText.phase(of: viewModel.operationState) else { return nil }
        return .run(run, phase)
    }

    var body: some View {
        if let stage {
            TaskScreen(phase: stage.phase, header: header(stage), footer: footer(stage), onLeave: viewModel.leaveTask) {
                switch stage {
                case .review(let pending, let text):
                    BrewUninstallReview(text: text, commands: pending.commands, openRows: initiallyOpen)
                case .adopt(let text):
                    BrewAdoptReview(text: text)
                case .run(let run, let phase):
                    runContent(run, phase)
                }
            }
            // An app can come back, or change, while Pare is in the background.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                viewModel.refreshReview()
            }
            .onAppear { openLogOnFailure(from: 0) }
            .onChange(of: viewModel.operationLog.count) { _ in openLogOnFailure(from: checkedLines) }
            .onChange(of: stage.phase) { _ in openLogOnFailure(from: checkedLines) }
        }
    }

    /// The log opens by itself when something failed; closing it again is the user's choice.
    private func openLogOnFailure(from start: Int) {
        let log = viewModel.operationLog
        let fresh = log.dropFirst(min(start, log.count))
        checkedLines = log.count
        let hasFailed: Bool
        switch viewModel.operationState {
        case .failed, .partiallySucceeded: hasFailed = viewModel.taskRun != nil
        case .idle, .running, .succeeded, .stopped: hasFailed = false
        }
        if startsWithLogOpen || hasFailed || fresh.contains(where: BrewLogView.isFailure) { isLogOpen = true }
    }

    private func runContent(_ run: BrewTaskRun, _ phase: TaskPhase) -> some View {
        let state = viewModel.operationState
        let lines = phase == .result
            ? Array(BrewRunText.shownLines(run: run, state: state, summary: viewModel.operationSummary).dropFirst()) : []
        return BrewRunContent(
            lines: lines, lineColor: lineColor,
            items: BrewRunText.items(run: run, state: state, canStop: viewModel.canStopOperation),
            log: viewModel.operationLog, isLogOpen: $isLogOpen
        )
    }

    private var lineColor: Color {
        switch viewModel.operationState {
        case .succeeded: return AppTheme.success
        case .failed: return AppTheme.review
        case .idle, .running, .partiallySucceeded, .stopped: return AppTheme.warning
        }
    }

    private func header(_ stage: Stage) -> TaskHeaderModel {
        switch stage {
        case .review(_, let text):
            return TaskHeaderModel(
                backTitle: AppDestination.homebrew.title, title: text.title, facts: text.facts,
                announcement: ([text.title, text.facts] + text.warnings).joined(separator: " ")
            )
        case .adopt(let text):
            return TaskHeaderModel(
                backTitle: AppDestination.homebrew.title, title: text.title, facts: text.facts,
                announcement: ([text.title, text.facts] + [text.note].compactMap { $0 }).joined(separator: " ")
            )
        case .run(let run, _):
            return BrewRunText.header(run: run, state: viewModel.operationState, summary: viewModel.operationSummary)
        }
    }

    private func footer(_ stage: Stage) -> TaskFooterModel {
        switch stage {
        case .review(let pending, let text):
            return BrewTaskText.footer(
                text, canConfirm: pending.canConfirm, waitingFor: viewModel.taskRunWaitsFor,
                confirm: viewModel.confirmPendingOperation
            )
        case .adopt(let text):
            return BrewTaskText.adoptFooter(text, waitingFor: viewModel.taskRunWaitsFor, confirm: viewModel.confirmPendingOperation)
        case .run(_, .result):
            return BrewRunText.resultFooter(repairs: viewModel.repairs, passwordCommands: viewModel.passwordCommands)
        case .run:
            return BrewRunText.progressFooter(
                state: viewModel.operationState, canStop: viewModel.canStopOperation, stop: viewModel.stopOperation
            )
        }
    }
}
