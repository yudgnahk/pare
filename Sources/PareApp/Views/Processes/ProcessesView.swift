import SwiftUI
import PareCore

/// Process tree: which branch of processes holds memory and CPU; quitting is opt-in per row.
struct ProcessesView: View {
    @ObservedObject var viewModel: ProcessMonitorViewModel
    /// Refreshed on appear; the verdict reads it through the view model at each sample.
    let volume: VolumeUsageModel
    @Environment(\.runningTaskLabel) private var runningTask
    @Environment(\.pareDisplayScale) private var scale
    /// Each window's copy of the tab is its own sampling host; all windows share one view model.
    @State private var hostID = UUID()
    @State private var isWindowVisible = true

    private var screen: ProcessScreenModel { viewModel.screen }

    var body: some View {
        ModuleChrome(destination: .processes) {
            content
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.bottom, AppTheme.Spacing.pageVertical)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if viewModel.showsQuitBar {
                ProcessQuitBar(viewModel: viewModel)
                    .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                    .padding(.bottom, AppTheme.Spacing.lg)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .motionAwareAnimation(AppTheme.Motion.standard, value: viewModel.showsQuitBar)
        .sheet(item: $viewModel.quitRequest) { request in
            CleanConfirmationSheet(
                config: ProcessQuitSheets.quit(request),
                busyLabel: runningTask,
                onCancel: { viewModel.quitRequest = nil },
                onConfirm: { viewModel.confirmQuit() }
            )
        }
        .sheet(item: $viewModel.forceQuitRequest) { request in
            CleanConfirmationSheet(
                config: ProcessQuitSheets.forceQuit(request),
                busyLabel: runningTask,
                onCancel: { viewModel.forceQuitRequest = nil },
                onConfirm: { viewModel.confirmForceQuit() }
            )
        }
        .background(WindowOcclusionReader { visible in
            isWindowVisible = visible
            viewModel.setWindowVisible(visible, host: hostID)
        })
        .onAppear {
            volume.refresh()
            viewModel.activate(host: hostID, visible: isWindowVisible)
        }
        .onDisappear { viewModel.deactivate(host: hostID) }
    }

    @ViewBuilder
    private var content: some View {
        switch (screen.loadState, screen.processCount == 0) {
        case (.error(let message), true) where !screen.hasReadings:
            ProcessesUnavailableView(title: "Processes unavailable", message: message)
        case (.loaded, true):
            EmptyStateView(
                icon: "cpu",
                message: "No processes found",
                tint: DestinationStyle.tint(for: .processes)
            )
        case (.error, _), (_, false):
            let listHeight = scale.scaled(Self.minListHeight)
            // Large text in a small window: the page scrolls instead of leaving the list no row.
            ViewThatFits(in: .vertical) {
                cards { $0.frame(minHeight: listHeight) }
                ScrollView { cards { $0.frame(height: listHeight) } }
            }
        case (_, true):
            LoadingStateView(message: "Reading processes…")
        }
    }

    /// Toolbar, chips, header and a few rows, before scale.
    private static let minListHeight: CGFloat = 240

    private func cards<List: View>(@ViewBuilder list: (ProcessListCard) -> List) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            HealthCard(health: screen.health, vitals: screen.vitals, history: screen.history)
                .equatable()
            list(ProcessListCard(viewModel: viewModel, screen: screen, hostID: hostID))
        }
    }
}
