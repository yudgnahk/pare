import SwiftUI
import AppKit
import UniformTypeIdentifiers
import PareCore

struct HistoryView: View {
    @ObservedObject var viewModel: HistoryViewModel
    @Environment(\.pareDisplayScale) private var scale
    @State private var expandedIDs: Set<UUID> = []
    @State private var exportError: String?
    @State private var confirmingClear = false

    var body: some View {
        ModuleChrome(
            destination: .history,
            title: "Cleanup History",
            subtitle: "What Pare cleaned and what it can restore",
            actions: { headerActions }
        ) {
            VStack(spacing: 0) {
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
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(viewModel.transactions) { transaction in
                                TransactionCard(
                                    transaction: transaction,
                                    isExpanded: expandedIDs.contains(transaction.id),
                                    showsTrashHint: viewModel.showsTrashHint(for: transaction),
                                    restoringItemID: viewModel.restoringItemID,
                                    formatBytes: viewModel.formattedBytes,
                                    formatDate: viewModel.formattedDate,
                                    onToggle: {
                                        if expandedIDs.contains(transaction.id) {
                                            expandedIDs.remove(transaction.id)
                                        } else {
                                            expandedIDs.insert(transaction.id)
                                        }
                                    },
                                    onRestoreItem: { item in
                                        Task { await viewModel.restoreItem(item) }
                                    }
                                )
                            }
                        }
                        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                        .padding(.top, AppTheme.Spacing.sm)
                        .padding(.bottom, AppTheme.Spacing.pageVertical)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { viewModel.load() }
        .alert(
            "Export Failed",
            isPresented: Binding(
                get: { exportError != nil },
                set: { if !$0 { exportError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { exportError = nil }
        } message: {
            Text(exportError ?? "")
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
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Export cleanup history")

            SecondaryActionButton(
                title: "Clear History",
                systemImage: "trash",
                role: .destructive
            ) {
                confirmingClear = true
            }
            .confirmationDialog(
                "Clear all cleanup history?",
                isPresented: $confirmingClear,
                titleVisibility: .visible
            ) {
                Button("Clear History", role: .destructive) { viewModel.clearAll() }
                // Return cancels: cleared records can't be restored.
                Button("Cancel", role: .cancel) {}
                    .keyboardShortcut(.defaultAction)
            } message: {
                Text("Pare can no longer restore these.")
            }
            .help("Delete all history records.")
        }
    }

    // MARK: Export

    private func exportJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "pare-history.json"
        panel.message = "Choose where to save the cleanup history"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(viewModel.transactions)
            try data.write(to: url, options: .atomicWrite)
        } catch {
            // R0.9: export failures must be visible, not silently dropped.
            exportError = "Could not export JSON: \(error.localizedDescription)"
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
            exportError = "Could not export CSV: \(error.localizedDescription)"
        }
    }
}

// MARK: - TransactionCard

private struct TransactionCard: View {
    @Environment(\.pareDisplayScale) private var scale
    let transaction: CleanupTransaction
    let isExpanded: Bool
    let showsTrashHint: Bool
    let restoringItemID: String?
    let formatBytes: (Int64) -> String
    let formatDate: (Date) -> String
    let onToggle: () -> Void
    let onRestoreItem: (CleanupItem) -> Void

    var body: some View {
        let summary = HistoryRecordSummary(transaction: transaction)
        GlassCard {
            VStack(alignment: .leading, spacing: 0) {
                // Session header row
                Button(action: onToggle) {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Image(systemName: summary.icon)
                                    .font(scale.font(13, weight: .semibold))
                                    .foregroundStyle(summary.hasUnfinished ? AppTheme.warning : AppTheme.success)
                                Text(formatDate(transaction.timestamp))
                                    .font(scale.font(14, weight: .bold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                if transaction.isDryRun {
                                    Text("DRY RUN")
                                        .font(scale.font(10, weight: .bold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(AppTheme.warning.opacity(0.2), in: Capsule())
                                        .foregroundStyle(AppTheme.warning)
                                }
                            }
                            Text("\(summary.countText) · \(transaction.profileName) profile")
                                .font(scale.font(12, weight: .medium))
                                .foregroundStyle(AppTheme.textSecondary)
                            if transaction.measuredBytesFreed != nil {
                                ReclaimSummaryText(
                                    summary: ReclaimSummary(transaction: transaction),
                                    showsTrashHint: showsTrashHint
                                )
                            }
                        }

                        Spacer()

                        if let bytes = summary.sizeBytes {
                            Text(formatBytes(bytes))
                                .font(scale.font(15, weight: .bold, design: .rounded))
                                .foregroundStyle(AppTheme.textPrimary)
                        }

                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(scale.font(12, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .buttonStyle(.borderless)

                if isExpanded {
                    Divider()
                        .opacity(0.15)
                        .padding(.vertical, 10)

                    VStack(spacing: 8) {
                        ForEach(summary.rows) { row in
                            CleanupItemRow(
                                item: row.item,
                                status: row.status,
                                isRestoring: restoringItemID == row.item.originalPath,
                                formatBytes: formatBytes,
                                onRestore: { onRestoreItem(row.item) }
                            )
                        }
                    }
                }
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: isExpanded)
    }
}

// MARK: - CleanupItemRow

private struct CleanupItemRow: View {
    @Environment(\.pareDisplayScale) private var scale
    let item: CleanupItem
    let status: HistoryItemStatus
    let isRestoring: Bool
    let formatBytes: (Int64) -> String
    let onRestore: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.fill")
                .font(scale.font(11, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary.opacity(0.6))
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text((item.originalPath as NSString).lastPathComponent)
                    .font(scale.font(12, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Text(item.originalPath)
                    .font(scale.font(10, weight: .medium, design: .monospaced))
                    .foregroundStyle(AppTheme.textSecondary.opacity(0.6))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Text(formatBytes(item.sizeBytes))
                .font(scale.font(11, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.textSecondary)

            if let label = status.label {
                Text(label)
                    .font(scale.font(12, weight: .medium))
                    .foregroundStyle(status == .unfinished ? AppTheme.warning : AppTheme.textSecondary)
            }

            if status == .restorable {
                Button(action: onRestore) {
                    if isRestoring {
                        ProgressView().scaleEffect(0.7)
                    } else {
                        Text("Restore")
                            .font(scale.font(12, weight: .semibold))
                            .foregroundStyle(AppTheme.accent)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(isRestoring)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(AppTheme.Hairline.faint, in: RoundedRectangle(cornerRadius: AppTheme.Radius.sm, style: .continuous))
    }
}
