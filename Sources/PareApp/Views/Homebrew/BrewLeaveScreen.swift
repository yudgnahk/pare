import AppKit
import PareCore
import SwiftUI

/// Leave Homebrew on the task frame: what stays, the run with its log, then how it ended.
struct BrewLeaveScreen: View {
    @ObservedObject var viewModel: HomebrewManagerViewModel
    /// Observed so the waiting line comes and goes with the work it names.
    @ObservedObject var tasks: TaskCenter

    /// Open from the start: the log is the only progress a leave has.
    @State private var isLogOpen = true

    var body: some View {
        let state = viewModel.operationState
        if let leaving = viewModel.leaving, let phase = BrewLeaveText.phase(of: leaving, state: state) {
            TaskScreen(
                phase: phase, header: BrewLeaveText.header(leaving, state: state, summary: viewModel.operationSummary),
                footer: footer(leaving, phase), question: phase == .progress ? question : nil, onLeave: viewModel.leaveTask
            ) {
                if phase == .review {
                    BrewLeaveReview(cask: leaving.cask, quitsApp: quitsApp)
                } else {
                    BrewLeaveRunContent(
                        lines: phase == .result
                            ? BrewLeaveText.resultLines(leaving, state: state, summary: viewModel.operationSummary) : [],
                        log: viewModel.operationLog, isLogOpen: $isLogOpen
                    )
                }
            }
        }
    }

    private var quitsApp: Binding<Bool> {
        Binding(get: { viewModel.leaving?.quitsApp ?? false }, set: { viewModel.setLeaveQuitsApp($0) })
    }

    /// Each card answers its own question, so a late click can't answer a newer one.
    private var question: InlineQuestion? {
        viewModel.forceQuitQuestion.map { asked in
            BrewLeaveText.question(asked) { viewModel.answerForceQuit($0, to: asked.id) }
        }
    }

    private func footer(_ leaving: BrewLeaveTask, _ phase: TaskPhase) -> TaskFooterModel {
        switch phase {
        case .review:
            return BrewLeaveText.reviewFooter(waitingFor: viewModel.taskRunWaitsFor, confirm: viewModel.confirmLeaveHomebrew)
        case .progress:
            return BrewRunText.progressFooter(
                state: viewModel.operationState, canStop: viewModel.canStopOperation, stop: viewModel.stopOperation
            )
        case .result:
            return BrewLeaveText.resultFooter(leaving) { NSWorkspace.shared.activateFileViewerSelecting($0) }
        }
    }
}

/// What a leave keeps and what Homebrew does on the way, then the one choice.
struct BrewLeaveReview: View {
    let cask: BrewCask
    @Binding var quitsApp: Bool

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        TaskGroupCard(title: cask.installedAppNames.first ?? cask.token) {
            ForEach(BrewLeaveText.reviewLines(for: cask), id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
                    Text("•")
                        .foregroundStyle(AppTheme.accent)
                        .accessibilityHidden(true)
                    Text(line)
                        .font(scale.font(13))
                        .foregroundStyle(AppTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        Toggle(BrewLeaveText.quitTick, isOn: $quitsApp)
            .toggleStyle(.checkbox)
            .font(scale.font(13))
    }
}

/// Progress and Result of a leave: why it failed, in full, and the log.
struct BrewLeaveRunContent: View {
    let lines: [String]
    let log: [String]
    @Binding var isLogOpen: Bool

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.xs)) {
                // A path in the reason is where the kept copy is: never cut, and selectable.
                ForEach(lines, id: \.self) { line in
                    Text(line)
                        .font(scale.font(12, weight: .semibold))
                        .foregroundStyle(AppTheme.review)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
        BrewLogDisclosure(lines: log, isOpen: $isLogOpen)
    }
}
