import SwiftUI
import PareCore

/// Process tree: which branch of processes holds memory and CPU; quitting is opt-in per row.
struct ProcessesView: View {
    @ObservedObject var viewModel: ProcessMonitorViewModel
    @ObservedObject var volume: VolumeUsageModel
    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.runningTaskLabel) private var runningTask
    /// Each window's copy of the tab is its own sampling host; all windows share one view model.
    @State private var hostID = UUID()
    @State private var isWindowVisible = true

    private var health: SystemHealth {
        SystemHealth.make(vitals: viewModel.vitals, volume: volume.usage, tree: viewModel.tree, history: viewModel.history)
    }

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
        switch (viewModel.state, viewModel.tree.roots.isEmpty) {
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
                if case .error(let message) = viewModel.state {
                    ErrorBanner(message: message)
                }
                SystemVitalsPanel(health: health, vitals: viewModel.vitals, volume: volume.usage)
                if !viewModel.kinds.isEmpty {
                    ProcessKindStrip(kinds: viewModel.kinds) { viewModel.expandBranches(containing: $0) }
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
                    Text("\(viewModel.tree.processCount) processes").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Memory").frame(width: ProcessColumns.memory(scale), alignment: .trailing)
                        .help(ProcessFormat.memoryHelp)
                    Text("Resident").frame(width: ProcessColumns.resident(scale), alignment: .trailing)
                        .help(ProcessFormat.residentHelp)
                    Text("CPU").frame(width: ProcessColumns.cpu(scale), alignment: .trailing)
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(viewModel.rows) { row in
                            ProcessTreeRowView(
                                row: row,
                                canOpenPaseo: viewModel.canOpenPaseo,
                                eligibility: viewModel.eligibility[row.id],
                                isSelected: viewModel.selection.contains(row.id),
                                isQuitting: viewModel.isQuitting,
                                onToggle: { viewModel.toggle(row.id) },
                                onOpenInPaseo: { viewModel.openInPaseo($0) },
                                onSelect: { viewModel.toggleSelection(row.id) },
                                onQuit: { viewModel.requestQuit(only: row.id) }
                            )
                        }
                    }
                    .padding(.vertical, AppTheme.Spacing.xs)
                    // Room for the floating quit bar so the last row never hides under it.
                    .padding(.bottom, viewModel.showsQuitBar ? scale.space(88) : 0)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Column widths shared by the header and every row.
enum ProcessColumns {
    static func checkbox(_ scale: DisplayScale) -> CGFloat { scale.scaled(18) }
    static func memory(_ scale: DisplayScale) -> CGFloat { scale.scaled(96) }
    static func resident(_ scale: DisplayScale) -> CGFloat { scale.scaled(96) }
    static func cpu(_ scale: DisplayScale) -> CGFloat { scale.scaled(64) }
}

enum ProcessFormat {
    static let memoryHelp = "Memory as Activity Monitor shows it, including compressed and swapped pages."
    static let residentHelp = "In RAM right now; shared pages count in every process using them."

    static func memory(_ bytes: UInt64) -> String {
        ScanReportPresenter.formatMemory(Int64(clamping: bytes))
    }

    /// Quiet time is shown only once it says something: two minutes without CPU.
    static let minQuietSeconds: Double = 120

    /// "0% CPU · 7 min" for a branch quiet at least `minQuietSeconds`.
    static func quiet(_ seconds: Double?) -> String? {
        guard let seconds, seconds >= minQuietSeconds else { return nil }
        return "0% CPU · " + duration(seconds)
    }

    /// "<1 min", "52 min", "3 h", "2 d".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 1 { return "<1 min" }
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 24 * 60 { return "\(minutes / 60) h" }
        return "\(minutes / (24 * 60)) d"
    }

    /// VoiceOver value for a row's numbers: "Memory 1.2 GB, resident 800 MB, CPU 3.2%".
    static func accessibilityValue(_ node: ProcessNode) -> String {
        let cpuText = node.branchCPUPercent == nil ? "not measured yet" : cpu(node.branchCPUPercent)
        return "Memory \(memory(node.branchFootprintBytes)), resident \(memory(node.branchResidentBytes)), CPU \(cpuText)"
    }

    /// "—" until a second sample makes CPU measurable.
    static func cpu(_ percent: Double?) -> String {
        guard let percent else { return "—" }
        return percent < 0.1 ? "0%" : String(format: percent < 10 ? "%.1f%%" : "%.0f%%", percent)
    }
}
