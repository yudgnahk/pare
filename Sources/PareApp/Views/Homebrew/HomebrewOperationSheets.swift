import SwiftUI

/// The confirmation of an upgrade or an adopt, then every operation's log and report; shared by the Homebrew and Apps tabs.
private struct HomebrewOperationSheets: ViewModifier {
    @ObservedObject var viewModel: HomebrewManagerViewModel
    let onDone: () -> Void
    @Environment(\.runningTaskLabel) private var runningTask

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $viewModel.showOperationSheet, onDismiss: onDone) {
                BrewOperationSheet(viewModel: viewModel)
            }
            .sheet(item: $viewModel.sheetConfirmation) { pending in
                HomebrewConfirmationSheet(
                    // Read live: Adopt fills in what Homebrew says while the sheet is open.
                    pending: viewModel.sheetConfirmation ?? pending,
                    busyLabel: runningTask,
                    onCancel: { viewModel.cancelConfirmation() },
                    onConfirm: { viewModel.confirmPendingOperation() }
                )
            }
    }
}

extension View {
    func homebrewOperationSheets(_ viewModel: HomebrewManagerViewModel, onDone: @escaping () -> Void = {}) -> some View {
        modifier(HomebrewOperationSheets(viewModel: viewModel, onDone: onDone))
    }
}
