import SwiftUI
import PareCore

/// Process tree: which branch of processes holds memory and CPU; quitting is opt-in per row.
struct ProcessesView: View {
    @ObservedObject var viewModel: ProcessMonitorViewModel
    /// Refreshed on appear; the verdict reads it through the view model at each sample.
    let volume: VolumeUsageModel
    @Environment(\.pareDisplayScale) private var scale
    /// Each window's copy of the tab is its own sampling host; all windows share one view model.
    @State private var hostID = UUID()
    @State private var isWindowVisible = true
    @State private var clickArea = OutsideClickArea()
    @State private var quitBarHeight: CGFloat = 0
    @State private var reveal: ProcessRevealRequest?

    private var screen: ProcessScreenModel { viewModel.screen }

    var body: some View {
        ModuleChrome(destination: .processes) {
            content
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.bottom, AppTheme.Spacing.pageVertical)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { quitBar }
        .motionAwareAnimation(AppTheme.Motion.standard, value: viewModel.showsQuitBar)
        .background(OutsideClickReader(area: clickArea, isActive: viewModel.isAsking) { viewModel.cancelQuestion() })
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
    private var quitBar: some View {
        if let state = screen.quitBar {
            ProcessQuitBar(viewModel: viewModel, state: state)
                .background(OutsideClickQuestion(area: clickArea))
                .background(GeometryReader { Color.clear.preference(key: ProcessQuitBarHeightKey.self, value: $0.size.height) })
                .onPreferenceChange(ProcessQuitBarHeightKey.self) { quitBarHeight = $0 }
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.bottom, AppTheme.Spacing.lg)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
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

    private func select(_ id: ProcessID) {
        viewModel.selectSuggestion(id)
        if viewModel.selection.contains(id) { reveal = ProcessRevealRequest(id: id, count: (reveal?.count ?? 0) + 1) }
    }

    /// Toolbar, chips, header, a few rows and the macOS line, before scale.
    private static let minListHeight: CGFloat = 280

    /// The rows scroll clear of the floating bar, however tall its question is.
    private var listInset: CGFloat { screen.quitBar == nil ? 0 : quitBarHeight + AppTheme.Spacing.lg }

    private func cards<List: View>(@ViewBuilder list: (ProcessListCard) -> List) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            HealthCard(
                health: screen.health, vitals: screen.vitals, history: screen.history,
                suggestions: screen.suggestions, isQuitting: viewModel.isQuitting,
                onSelect: { select($0) },
                onAim: { viewModel.setAiming($0, at: .suggestions, host: hostID) }
            )
            .equatable()
            list(ProcessListCard(viewModel: viewModel, screen: screen, hostID: hostID, bottomInset: listInset, reveal: reveal))
        }
    }
}
