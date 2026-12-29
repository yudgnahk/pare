import SwiftUI

/// Sub-page that lists saved folders: Add Folder, an optional error row and the rows.
struct PathListPage<Rows: View>: View {
    let header: TaskHeaderModel
    var errorMessage: String?
    let isEmpty: Bool
    let emptyState: EmptyStateView
    let onAdd: () -> Void
    let onBack: () -> Void
    @ViewBuilder let rows: () -> Rows

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        SubPageScreen(header: header, onBack: onBack) {
            addButton
            if let errorMessage {
                errorRow(errorMessage)
            }
            list
        }
    }

    private var addButton: some View {
        SecondaryActionButton(title: "Add Folder…", systemImage: "folder.badge.plus", role: .accent, action: onAdd)
    }

    private func errorRow(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(scale.font(12, weight: .semibold))
                .foregroundStyle(AppTheme.warning)
            Text(message)
                .font(scale.font(12, weight: .medium))
                .foregroundStyle(AppTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(scale.space(AppTheme.Spacing.sm))
        .background(AppTheme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: AppTheme.Radius.row, style: .continuous))
    }

    /// An empty list with an error may just be unreadable, so it does not claim to be empty.
    @ViewBuilder
    private var list: some View {
        if isEmpty, errorMessage == nil {
            emptyState
                .padding(.top, scale.space(AppTheme.Spacing.xl))
        } else if !isEmpty {
            LazyVStack(spacing: scale.space(AppTheme.Spacing.sm)) {
                rows()
            }
        }
    }
}
