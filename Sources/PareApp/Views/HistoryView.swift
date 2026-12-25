import SwiftUI
import AppKit
import UniformTypeIdentifiers
import PareCore

struct HistoryView: View {
    @ObservedObject var viewModel: HistoryViewModel
    /// Told why an export was not written.
    let onExportFailed: (String) -> Void
    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.runningTaskLabel) private var runningTask
    @State private var expandedIDs: Set<UUID> = []

    var body: some View {
        ModuleChrome(
            destination: .history,
            actions: { headerActions }
        ) {
            VStack(spacing: 0) {
                clearQuestion
                if let error = viewModel.errorMessage {
                    ErrorBanner(message: error) {
                        viewModel.errorMessage = nil
                    }
                    .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                    .padding(.bottom, 12)
                }

                if viewModel.transactions.isEmpty {
                    EmptyStateView(
                        icon: "clock.arrow.circlepath",
                        message: "No cleanups yet.",
                        tint: DestinationStyle.tint(for: .history)
                    )
                } else {
                    ledgerLines
                    recordList
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { viewModel.load() }
        .inlineConfirmPage(isArmed: viewModel.isConfirmingClear, cancel: viewModel.cancelClear)
    }

    /// Under the header, not in it: the header is laid out in two versions, and the question must exist once.
    @ViewBuilder
    private var clearQuestion: some View {
        if viewModel.isConfirmingClear {
            InlineConfirm(
                isArmed: Binding(get: { viewModel.isConfirmingClear }, set: { if !$0 { viewModel.cancelClear() } }),
                question: "Clear all cleanup history?", details: ["Pare can no longer restore these."],
                confirmTitle: "Clear History", waitingFor: clearWaitsFor, onConfirm: viewModel.confirmClear
            ) { EmptyView() }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.bottom, AppTheme.Spacing.md)
        }
    }

    private var clearWaitsFor: String? { runningTask ?? viewModel.restoringLabel }

    private var recordList: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(viewModel.transactions) { transaction in
                    TransactionCard(
                        transaction: transaction,
                        summary: HistoryRecordSummary(
                            transaction: transaction, places: viewModel.itemPlaces
                        ),
                        isExpanded: expandedIDs.contains(transaction.id),
                        showsTrashHint: viewModel.showsTrashHint(for: transaction),
                        isRestoring: viewModel.restoringRecordID == transaction.id,
                        canRestore: viewModel.restoringRecordID == nil,
                        report: viewModel.restoreReports[transaction.id],
                        formatBytes: viewModel.formattedBytes,
                        formatDate: viewModel.formattedDate,
                        onToggle: { expandedIDs = expandedIDs.symmetricDifference([transaction.id]) },
                        onRestoreItem: { item in
                            Task { await viewModel.restoreItem(item, in: transaction) }
                        },
                        onRestoreAll: { Task { await viewModel.restoreAll(in: transaction) } }
                    )
                }
            }
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.top, AppTheme.Spacing.sm)
            .padding(.bottom, AppTheme.Spacing.pageVertical)
            .roomForShellNotice()
        }
    }

    @ViewBuilder
    private var ledgerLines: some View {
        let ledger = viewModel.ledger
        let lines = [ledger.permanentText, ledger.text].compactMap { $0 }
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(lines, id: \.self) { Text($0) }
            }
            .font(scale.font(12, weight: .medium))
            .foregroundStyle(AppTheme.textSecondary)
            .help(CleanupLedger.helpText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.bottom, AppTheme.Spacing.sm)
        }
    }

    @ViewBuilder
    private var headerActions: some View {
        if !viewModel.transactions.isEmpty {
            Menu {
                Button("Export as JSON…") { exportJSON() }
                Button("Export as CSV…") { exportCSV() }
            } label: {
                exportLabel
            }
            // A borderless menu is drawn by AppKit, which ignores the label's font.
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Export cleanup history")

            // The question takes the button's place.
            if !viewModel.isConfirmingClear {
                SecondaryActionButton(
                    title: "Clear History", systemImage: "trash", role: .destructive, isEnabled: clearWaitsFor == nil,
                    action: viewModel.requestClear
                )
                .waits(for: clearWaitsFor, help: "Delete all history records.")
            }
        }
    }

    // MARK: Export

    private var exportLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "square.and.arrow.up")
            Text("Export")
            Image(systemName: "chevron.down")
                .font(scale.font(9, weight: .semibold))
        }
        .font(scale.font(13, weight: .semibold))
        .foregroundStyle(AppTheme.textPrimary)
        .padding(.horizontal, scale.space(12))
        .frame(height: scale.space(AppTheme.Control.secondaryHeight))
        .background(AppTheme.Fill.hover, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(AppTheme.Hairline.strong, lineWidth: 1))
        .contentShape(Capsule(style: .continuous))
    }

    private func exportJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "pare-history.json"
        panel.message = "Choose where to save the cleanup history"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try HistoryJSON.data(for: viewModel.transactions)
            try data.write(to: url, options: .atomicWrite)
        } catch {
            onExportFailed("Could not export JSON: \(error.localizedDescription)")
        }
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "pare-history.csv"
        panel.message = "Choose where to save the cleanup history as CSV"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let csv = HistoryCSV.text(for: viewModel.transactions)
        do {
            try Data(csv.utf8).write(to: url, options: .atomicWrite)
        } catch {
            onExportFailed("Could not export CSV: \(error.localizedDescription)")
        }
    }
}
