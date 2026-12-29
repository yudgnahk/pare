import PareCore
import SwiftUI

/// One past clean or uninstall: a header row and, when expanded, its items and why others stayed.
struct TransactionCard: View {
    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.runningTaskLabel) private var runningTask
    let transaction: CleanupTransaction
    let summary: HistoryRecordSummary
    let isExpanded: Bool
    let showsTrashHint: Bool
    let isRestoring: Bool
    /// False while any record is being restored.
    let canRestore: Bool
    let report: RestoreReport?
    let formatBytes: (Int64) -> String
    let formatDate: (Date) -> String
    let onToggle: () -> Void
    let onRestoreItem: (CleanupItem) -> Void
    let onRestoreAll: () -> Void

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 0) {
                Button(action: onToggle) { header }
                    .buttonStyle(.borderless)

                if isExpanded {
                    Divider()
                        .opacity(0.15)
                        .padding(.vertical, 10)
                    details
                }
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: isExpanded)
    }

    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                titleRow
                Text(transaction.profileName == "all" ? summary.countText : "\(transaction.profileName) · \(summary.countText)")
                    .font(scale.font(12, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                if transaction.measuredBytesFreed != nil {
                    ReclaimSummaryText(summary: ReclaimSummary(transaction: transaction), showsTrashHint: showsTrashHint)
                }
            }

            Spacer()

            if let bytes = summary.sizeBytes, bytes > 0 {
                Text(formatBytes(bytes))
                    .font(scale.font(15, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.textPrimary)
            }

            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                .font(scale.font(12, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
        }
    }

    private var titleRow: some View {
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
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            restoreBar
            ForEach(summary.rows) { row in
                CleanupItemRow(
                    item: row.item,
                    status: row.status,
                    failure: row.status.offersRestore ? report?.message(for: row.item) : nil,
                    note: row.status == .restored ? report?.note(for: row.item) : nil,
                    canRestore: canRestore,
                    formatBytes: formatBytes,
                    onRestore: { onRestoreItem(row.item) }
                )
            }
            if !summary.skipLines.isEmpty {
                SkipReasonList(lines: summary.skipLines)
                    .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private var restoreBar: some View {
        // A single item says it all in its row.
        let failed = report.flatMap { $0.failures.isEmpty || $0.restoredCount + $0.failures.count < 2 ? nil : $0.title }
        if summary.offersRestoreAll || isRestoring || failed != nil {
            HStack(spacing: 10) {
                if let failed, !isRestoring {
                    Text(failed)
                        .font(scale.font(12, weight: .semibold))
                        .foregroundStyle(AppTheme.warning)
                }
                Spacer()
                if isRestoring {
                    ProgressView().controlSize(.small)
                } else if summary.offersRestoreAll {
                    Button("Restore All", action: onRestoreAll)
                        .buttonStyle(.borderless)
                        .font(scale.font(12, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                        .disabled(!canRestore)
                        .waits(for: runningTask)
                }
            }
            .padding(.horizontal, 10)
        }
    }
}

// MARK: - CleanupItemRow

private struct CleanupItemRow: View {
    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.runningTaskLabel) private var runningTask
    let item: CleanupItem
    let status: HistoryItemStatus
    /// Why the last restore left this item in the Trash.
    let failure: String?
    /// What the user should know about an item that is back.
    let note: String?
    let canRestore: Bool
    let formatBytes: (Int64) -> String
    let onRestore: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.fill")
                .font(scale.font(11, weight: .medium))
                .foregroundStyle(AppTheme.textTertiary)
                .frame(width: 16)

            nameAndPath

            Spacer()

            // A link has no size of its own.
            if item.sizeBytes > 0 {
                Text(formatBytes(item.sizeBytes))
                    .font(scale.font(11, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.textSecondary)
            }

            if let label = status.label {
                Text(label)
                    .font(scale.font(12, weight: .medium))
                    .foregroundStyle(status == .unfinished ? AppTheme.warning : AppTheme.textSecondary)
            }

            if status.offersRestore {
                Button("Restore", action: onRestore)
                    .buttonStyle(.borderless)
                    .font(scale.font(12, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                    .disabled(!canRestore)
                    .waits(for: runningTask)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(AppTheme.Hairline.faint, in: RoundedRectangle(cornerRadius: AppTheme.Radius.sm, style: .continuous))
    }

    private var nameAndPath: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text((item.originalPath as NSString).lastPathComponent)
                .font(scale.font(12, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
            Text(item.originalPath)
                .font(scale.font(10, weight: .medium, design: .monospaced))
                .foregroundStyle(AppTheme.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let failure {
                Text(failure)
                    .font(scale.font(11, weight: .medium))
                    .foregroundStyle(AppTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note {
                Text(note)
                    .font(scale.font(11, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
    }
}
