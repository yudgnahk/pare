import SwiftUI
import PareCore

struct ExclusionListView: View {
    @ObservedObject var viewModel: ExclusionListViewModel

    var body: some View {
        PathListSheet(
            title: "Excluded Paths",
            subtitle: "Scans and cleanup skip these.",
            errorMessage: viewModel.errorMessage,
            isEmpty: viewModel.entries.isEmpty,
            emptyState: EmptyStateView(
                icon: "eye.slash",
                title: "No exclusions yet",
                message: "Add a folder, or right-click a finding → Exclude from Scans."
            ),
            onAdd: viewModel.addFolder
        ) {
            ForEach(viewModel.entries) { entry in
                ExclusionEntryRow(entry: entry) {
                    viewModel.remove(id: entry.id)
                }
            }
        }
    }
}

private struct ExclusionEntryRow: View {
    @Environment(\.pareDisplayScale) private var scale
    let entry: ExclusionEntry
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: entry.matchType == .prefix ? "folder.fill" : "doc.fill")
                .font(scale.font(13, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.path)
                    .font(scale.font(12, weight: .medium, design: .monospaced))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(entry.matchType == .prefix ? "prefix match" : "exact match")
                    .font(scale.font(10, weight: .medium))
                    .foregroundStyle(AppTheme.textTertiary)
            }

            Spacer()

            Button(action: onRemove) {
                Image(systemName: "trash")
                    .font(scale.font(13, weight: .semibold))
                    .foregroundStyle(AppTheme.review)
            }
            .buttonStyle(.borderless)
            .help("Remove exclusion")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.row, style: .continuous))
    }
}
