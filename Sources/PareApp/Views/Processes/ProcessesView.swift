import SwiftUI
import PareCore

/// Process tree: which branch of processes holds memory and CPU; quitting is opt-in per row.
struct ProcessesView: View {
    @ObservedObject var viewModel: ProcessMonitorViewModel
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        ModuleChrome(
            destination: .processes,
            subtitle: "Memory and CPU of your own processes, grouped under the process that started them."
        ) {
            content
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.bottom, AppTheme.Spacing.pageVertical)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if !viewModel.selection.isEmpty || viewModel.isQuitting || viewModel.quitMessage != nil {
                ProcessQuitBar(viewModel: viewModel)
                    .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                    .padding(.bottom, AppTheme.Spacing.lg)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(item: $viewModel.quitRequest) { request in
            CleanConfirmationSheet(
                config: ProcessQuitSheets.quit(request),
                onCancel: { viewModel.quitRequest = nil },
                onConfirm: { viewModel.confirmQuit() }
            )
        }
        .sheet(item: $viewModel.forceQuitRequest) { request in
            CleanConfirmationSheet(
                config: ProcessQuitSheets.forceQuit(request),
                onCancel: { viewModel.forceQuitRequest = nil },
                onConfirm: { viewModel.confirmForceQuit() }
            )
        }
        .onAppear { viewModel.start() }
        .onDisappear { viewModel.stop() }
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
                title: "No processes found",
                message: "Pare found no running processes owned by you.",
                tint: DestinationStyle.tint(for: .processes)
            )
        case (_, true):
            LoadingStateView(message: "Reading processes…")
        case (_, false):
            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                if case .error(let message) = viewModel.state {
                    ErrorBanner(message: message + " Showing the last reading.")
                }
                summary
                if !viewModel.kinds.isEmpty {
                    ProcessKindStrip(kinds: viewModel.kinds)
                }
                table
            }
        }
    }

    private var summary: some View {
        let tree = viewModel.tree
        return HStack(spacing: AppTheme.Spacing.lg) {
            summaryItem("Processes", value: "\(tree.processCount)")
            summaryItem("Memory", value: ProcessFormat.memory(tree.totalFootprintBytes))
                .help(ProcessFormat.memoryHelp)
            summaryItem("Resident", value: ProcessFormat.memory(tree.totalResidentBytes))
                .help(ProcessFormat.residentHelp)
            summaryItem("CPU", value: ProcessFormat.cpu(tree.totalCPUPercent))
            Spacer(minLength: 0)
        }
    }

    private func summaryItem(_ label: String, value: String) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(scale.caption)
                .foregroundStyle(AppTheme.textSecondary)
            Text(value)
                .font(scale.font(14, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }

    private var table: some View {
        GlassCard(padding: 0) {
            VStack(spacing: 0) {
                TableHeaderRow(spacing: AppTheme.Spacing.md) {
                    Color.clear.frame(width: ProcessColumns.checkbox(scale), height: 1)
                    Text("Name").frame(maxWidth: .infinity, alignment: .leading)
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
                                onToggle: { viewModel.toggle(row.id) },
                                onOpenInPaseo: { viewModel.openInPaseo($0) },
                                onSelect: { viewModel.toggleSelection(row.id) },
                                onQuit: { viewModel.requestQuit(only: row.id) }
                            )
                        }
                    }
                    .padding(.vertical, AppTheme.Spacing.xs)
                    // Room for the floating quit bar so the last row never hides under it.
                    .padding(.bottom, viewModel.selection.isEmpty ? 0 : scale.space(88))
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
    static let memoryHelp = "Memory, as Activity Monitor shows it. Includes memory macOS has compressed or moved to swap, so it can be far more than the RAM in use."
    static let residentHelp = "Resident: what sits in RAM right now, closer to the RAM quitting would free. Shared pages count in every process that maps them."

    static func memory(_ bytes: UInt64) -> String {
        ScanReportPresenter.formatBytes(Int64(clamping: bytes))
    }

    /// Quiet time is shown only once it says something: two minutes without CPU.
    static let minQuietSeconds: Double = 120

    /// "0 % CPU · 7 min" for a branch quiet at least `minQuietSeconds`.
    static func quiet(_ seconds: Double?) -> String? {
        guard let seconds, seconds >= minQuietSeconds else { return nil }
        return "0 % CPU · " + duration(seconds)
    }

    /// "<1 min", "52 min", "3 h", "2 d".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 1 { return "<1 min" }
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 24 * 60 { return "\(minutes / 60) h" }
        return "\(minutes / (24 * 60)) d"
    }

    /// "—" until a second sample makes CPU measurable.
    static func cpu(_ percent: Double?) -> String {
        guard let percent else { return "—" }
        return percent < 0.1 ? "0%" : String(format: percent < 10 ? "%.1f%%" : "%.0f%%", percent)
    }
}
