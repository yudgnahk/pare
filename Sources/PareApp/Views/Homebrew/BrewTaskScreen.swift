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
        guard let run = viewModel.taskRun, run.taskKind == .brewBatch,
              let phase = BrewRunText.phase(of: viewModel.operationState) else { return nil }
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
                    BrewRunStage(run: run, viewModel: viewModel).content(phase, isLogOpen: $isLogOpen)
                }
            }
            // An app can come back, or change, while Pare is in the background.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                viewModel.refreshReview()
            }
            .modifier(BrewLogAutoOpen(viewModel: viewModel, phase: stage.phase, startsOpen: startsWithLogOpen, isLogOpen: $isLogOpen))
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
                announcement: [text.title, text.facts, text.note].compactMap { $0 }.joined(separator: " ")
            )
        case .run(let run, _):
            return BrewRunStage(run: run, viewModel: viewModel).header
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
        case .run(let run, .result):
            return BrewRunStage(run: run, viewModel: viewModel).resultFooter
        case .run(let run, _):
            return BrewRunStage(run: run, viewModel: viewModel).progressFooter
        }
    }
}
