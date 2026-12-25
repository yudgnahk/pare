import AppKit
import SwiftUI

/// Homebrew's uninstall on the task frame; its run still shows in the operation sheet.
struct BrewTaskScreen: View {
    @ObservedObject var viewModel: HomebrewManagerViewModel
    /// Observed so the waiting line comes and goes with the work it names.
    @ObservedObject var tasks: TaskCenter
    /// Casks of a batch whose groups show from the start.
    var initiallyOpen: Set<String> = []

    var body: some View {
        if let pending = viewModel.pendingConfirmation, let text = BrewUninstallReviewText(pending) {
            TaskScreen(phase: .review, header: header(text), footer: footer(text, pending), onLeave: viewModel.leaveTask) {
                BrewUninstallReview(text: text, commands: pending.commands, openRows: initiallyOpen)
            }
            // An app can come back while Pare is in the background.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                viewModel.refreshReview()
            }
        }
    }

    private var waitingFor: String? { viewModel.busyCheck() }

    private func header(_ text: BrewUninstallReviewText) -> TaskHeaderModel {
        TaskHeaderModel(
            backTitle: AppDestination.homebrew.title, title: text.title, facts: text.facts,
            announcement: ([text.title, text.facts] + text.warnings).joined(separator: " ")
        )
    }

    private func footer(_ text: BrewUninstallReviewText, _ pending: HomebrewManagerViewModel.PendingConfirmation) -> TaskFooterModel {
        BrewTaskText.footer(
            text, canConfirm: pending.canConfirm, waitingFor: waitingFor, confirm: viewModel.confirmPendingOperation
        )
    }
}
