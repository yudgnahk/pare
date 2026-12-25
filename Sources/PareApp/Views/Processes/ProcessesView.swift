import AppKit
import SwiftUI
import PareCore

/// Process tree: which branch of processes holds memory and CPU; quitting is opt-in per row.
struct ProcessesView: View {
    @ObservedObject var viewModel: ProcessMonitorViewModel
    /// Refreshed on appear; the verdict reads it through the view model at each sample.
    let volume: VolumeUsageModel
    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.runningTaskLabel) private var runningTask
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
        case (.error(let message), true):
            EmptyStateView(
                icon: "exclamationmark.triangle",
                title: "Processes unavailable",
                message: message,
                tint: AppTheme.warning
            )
        case (.loaded, true):
            EmptyStateView(
                icon: "cpu",
                message: "No processes found",
                tint: DestinationStyle.tint(for: .processes)
            )
        case (_, true):
            LoadingStateView(message: "Reading processes…")
        case (_, false):
            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                if case .error(let message) = screen.loadState {
                    ErrorBanner(message: message)
                }
                HealthCard(health: screen.health, vitals: screen.vitals, history: screen.history)
                    .equatable()
                if !screen.kinds.isEmpty {
                    ProcessKindStrip(kinds: screen.kinds) { viewModel.expandBranches(containing: $0) }
                }
                table
            }
        }
    }

    private var table: some View {
        GlassCard(padding: 0) {
            VStack(spacing: 0) {
                TableHeaderRow(spacing: AppTheme.Spacing.md) {
                    Color.clear.frame(width: ProcessColumns.checkbox(scale), height: 1)
                    Text(screen.countText).frame(maxWidth: .infinity, alignment: .leading)
                    Text("Memory").frame(width: ProcessColumns.memory(scale), alignment: .trailing)
                        .help(ProcessFormat.memoryHelp)
                    Text("Resident").frame(width: ProcessColumns.resident(scale), alignment: .trailing)
                        .help(ProcessFormat.residentHelp)
                    Text("CPU").frame(width: ProcessColumns.cpu(scale), alignment: .trailing)
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(screen.rows) { row in
                            ProcessTreeRowView(
                                row: row,
                                isQuitting: viewModel.isQuitting,
                                onToggle: { viewModel.toggle(row.id) },
                                onOpenInPaseo: { viewModel.openInPaseo(row.id) },
                                onReveal: { reveal(row.id) },
                                onSelect: { viewModel.toggleSelection(row.id) },
                                onQuit: { viewModel.requestQuit(only: row.id) }
                            )
                            .equatable()
                        }
                    }
                    .padding(.vertical, AppTheme.Spacing.xs)
                    // Room for the floating quit bar so the last row never hides under it.
                    .padding(.bottom, viewModel.showsQuitBar ? scale.space(88) : 0)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onHover { viewModel.setAiming($0, at: .pointer, host: hostID) }
    }

    private func reveal(_ id: ProcessID) {
        guard let path = viewModel.finderPath(of: id) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}

/// Column widths shared by the header and every row.
enum ProcessColumns {
    static func checkbox(_ scale: DisplayScale) -> CGFloat { scale.scaled(18) }
    static func memory(_ scale: DisplayScale) -> CGFloat { scale.scaled(96) }
    static func resident(_ scale: DisplayScale) -> CGFloat { scale.scaled(96) }
    static func cpu(_ scale: DisplayScale) -> CGFloat { scale.scaled(64) }
}
