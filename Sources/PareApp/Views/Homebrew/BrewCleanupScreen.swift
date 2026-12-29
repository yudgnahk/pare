import PareCore
import SwiftUI

/// `brew cleanup` on the task frame: what Homebrew would remove, the run with its log, then how it ended.
struct BrewCleanupScreen: View {
    @ObservedObject var viewModel: HomebrewManagerViewModel
    /// Observed so the waiting line comes and goes with the work it names.
    @ObservedObject var tasks: TaskCenter

    /// Open from the start: the log is the only progress `brew cleanup` has.
    @State private var isLogOpen = true

    var body: some View {
        if let task = viewModel.cleanup {
            TaskScreen(
                phase: task.phase, header: BrewCleanupText.header(task), footer: footer(task), onLeave: viewModel.leaveTask
            ) {
                if let preview = task.preview {
                    BrewCleanupPreviewList(preview: preview)
                } else if let message = BrewCleanupText.message(task) {
                    BrewCleanupMessage(text: message, step: task.step)
                }
                if task.isStarted {
                    BrewLogDisclosure(lines: viewModel.operationLog, isOpen: $isLogOpen)
                }
            }
        }
    }

    private func footer(_ task: BrewCleanupTask) -> TaskFooterModel {
        switch task.phase {
        case .review:
            return BrewCleanupText.reviewFooter(
                task, waitingFor: viewModel.taskRunWaitsFor,
                arm: viewModel.armCleanupConfirm, confirm: viewModel.confirmCleanup
            )
        case .progress:
            return BrewCleanupText.progressFooter(task, stop: viewModel.stopCleanup)
        case .result:
            return TaskFooterModel()
        }
    }
}

/// Every path Homebrew named with its size, then the total.
struct BrewCleanupPreviewList: View {
    let preview: BrewCleanupPreview

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        TaskGroupCard(title: BrewCleanupText.listTitle, count: preview.items.count) {
            LazyVStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.xs)) {
                ForEach(preview.items, id: \.path) { item in
                    HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
                        // A path is never cut: it says what is deleted for good.
                        Text(item.path)
                            .font(scale.font(11, design: .monospaced))
                            .foregroundStyle(AppTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        Spacer(minLength: AppTheme.Spacing.sm)
                        Text(BrewCleanupText.size(item.bytes))
                            .font(scale.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        Text(BrewCleanupText.total(preview))
            .font(scale.font(13, weight: .semibold))
            .foregroundStyle(AppTheme.textPrimary)
    }
}

/// A state without a list: asking, nothing to clean, or why it failed, in full.
struct BrewCleanupMessage: View {
    let text: String
    let step: BrewCleanupTask.Step

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        HStack(spacing: scale.space(AppTheme.Spacing.sm)) {
            if step == .previewing { ProgressView().controlSize(.small) }
            Text(text)
                .font(scale.font(13))
                .foregroundStyle(isFailure ? AppTheme.warning : AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private var isFailure: Bool {
        if case .failed = step { return true }
        return false
    }
}
