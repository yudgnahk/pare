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
                                    summary: HistoryRecordSummary(
                                        transaction: transaction, goneTrashPaths: viewModel.goneTrashPaths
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
