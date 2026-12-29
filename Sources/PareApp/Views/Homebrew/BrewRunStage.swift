import SwiftUI

/// Progress and Result of the run the Homebrew engine holds, for whichever task screen draws it.
@MainActor
struct BrewRunStage {
    let run: BrewTaskRun
    let viewModel: HomebrewManagerViewModel

    var header: TaskHeaderModel {
        BrewRunText.header(run: run, state: viewModel.operationState, summary: viewModel.operationSummary)
    }

    var progressFooter: TaskFooterModel {
        BrewRunText.progressFooter(
            state: viewModel.operationState, canStop: viewModel.canStopOperation, stop: viewModel.stopOperation
        )
    }

    var resultFooter: TaskFooterModel {
        BrewRunText.resultFooter(repairs: viewModel.repairs, passwordCommands: viewModel.passwordCommands)
    }

    func content(_ phase: TaskPhase, isLogOpen: Binding<Bool>) -> BrewRunContent {
        let state = viewModel.operationState
        let lines = phase == .result
            ? Array(BrewRunText.shownLines(run: run, state: state, summary: viewModel.operationSummary).dropFirst()) : []
        return BrewRunContent(
            lines: lines, lineColor: lineColor,
            items: BrewRunText.items(run: run, state: state, canStop: viewModel.canStopOperation),
            log: viewModel.operationLog, isLogOpen: isLogOpen
        )
    }

    private var lineColor: Color {
        switch viewModel.operationState {
        case .succeeded: return AppTheme.success
        case .failed: return AppTheme.review
        case .idle, .running, .partiallySucceeded, .stopped: return AppTheme.warning
        }
    }
}

/// Opens the log by itself when something failed; closing it again is the user's choice.
struct BrewLogAutoOpen: ViewModifier {
    @ObservedObject var viewModel: HomebrewManagerViewModel
    let phase: TaskPhase
    var startsOpen = false
    @Binding var isLogOpen: Bool

    /// Log lines already searched for a failure.
    @State private var checkedLines = 0

    func body(content: Content) -> some View {
        content
            .onAppear { open(from: 0) }
            .onChange(of: viewModel.operationLog.count) { _ in open(from: checkedLines) }
            .onChange(of: phase) { _ in open(from: checkedLines) }
    }

    private func open(from start: Int) {
        let log = viewModel.operationLog
        let fresh = log.dropFirst(min(start, log.count))
        checkedLines = log.count
        let hasFailed: Bool
        switch viewModel.operationState {
        case .failed, .partiallySucceeded: hasFailed = viewModel.taskRun != nil
        case .idle, .running, .succeeded, .stopped: hasFailed = false
        }
        if startsOpen || hasFailed || fresh.contains(where: BrewLogView.isFailure) { isLogOpen = true }
    }
}
