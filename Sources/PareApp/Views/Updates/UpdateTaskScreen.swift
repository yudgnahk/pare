import AppKit
import SwiftUI

/// Every update on the task frame: the Review with its ticks and hand-overs, the run with its log, then what really changed.
struct UpdateTaskScreen: View {
    @ObservedObject var model: UpdateTaskModel
    @ObservedObject var homebrew: HomebrewManagerViewModel
    /// Observed so the waiting line comes and goes with the work it names.
    @ObservedObject var tasks: TaskCenter
    var startsWithCommandsOpen = false
    var startsWithLogOpen = false

    @State private var isLogOpen = false
    @State private var areCommandsOpen = false

    private enum Stage {
        case review(UpdateReviewText)
        case run(BrewRunStage, TaskPhase)

        var phase: TaskPhase {
            switch self {
            case .review: return .review
            case .run(_, let phase): return phase
            }
        }
    }

    /// The Review stays until the run has really started.
    private var stage: Stage? {
        if let review = model.review { return .review(UpdateReviewText(review)) }
        guard let run = model.run, let phase = BrewRunText.phase(of: homebrew.operationState) else { return nil }
        return .run(BrewRunStage(run: run, viewModel: homebrew), phase)
    }

    var body: some View {
        if let stage {
            TaskScreen(phase: stage.phase, header: header(stage), footer: footer(stage), onLeave: model.leaveTask) {
                switch stage {
                case .review(let text):
                    UpdateReviewList(text: text, areCommandsOpen: $areCommandsOpen, onToggle: model.toggle)
                    UpdateHandoffList(title: UpdateHandoffText.title, rows: model.handoffRows, onOpen: model.openHandoff)
                case .run(let run, let phase):
                    run.content(phase, isLogOpen: $isLogOpen)
                    let rows = model.handoffRows
                    UpdateHandoffList(title: UpdateHandoffText.updated, rows: rows.filter(\.isUpdated), onOpen: model.openHandoff)
                    UpdateHandoffList(title: UpdateHandoffText.stillToDo, rows: rows.filter { !$0.isUpdated }, onOpen: model.openHandoff)
                }
            }
            // An app can open, quit or be updated by the user while Pare is in the background.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.refreshReview()
                model.recheckHandoffs()
            }
            .onAppear {
                if startsWithCommandsOpen { areCommandsOpen = true }
                model.recheckHandoffs()
            }
            .modifier(BrewLogAutoOpen(viewModel: homebrew, phase: stage.phase, startsOpen: startsWithLogOpen, isLogOpen: $isLogOpen))
        }
    }

    private func header(_ stage: Stage) -> TaskHeaderModel {
        switch stage {
        case .review(let text): return UpdateTaskText.reviewHeader(text)
        case .run(let run, _): return run.header
        }
    }

    private func footer(_ stage: Stage) -> TaskFooterModel {
        switch stage {
        case .review(let text):
            return UpdateTaskText.reviewFooter(text, waitingFor: homebrew.taskRunWaitsFor, confirm: model.confirm)
        case .run(_, .result):
            return UpdateTaskText.resultFooter(
                repairs: homebrew.repairs, passwordCommands: homebrew.passwordCommands,
                retryCount: model.retryTargets.count, tryAgain: model.tryAgain
            )
        case .run(let run, _):
            return run.progressFooter
        }
    }
}
