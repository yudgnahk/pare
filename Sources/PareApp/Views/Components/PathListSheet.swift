import SwiftUI

/// Sheet that lists saved folders: title, Done, Add Folder, an optional error row and the rows.
struct PathListSheet<Rows: View>: View {
    let title: String
    let subtitle: String
    var subtitleHelp = ""
    var headerAlignment: VerticalAlignment = .center
    var listVerticalPadding: CGFloat = 16
    var errorMessage: String?
    let isEmpty: Bool
    let emptyState: EmptyStateView
    let onAdd: () -> Void
    @ViewBuilder let rows: () -> Rows

    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            AppBackgroundView()

            VStack(spacing: 0) {
                header
                addButton
                Divider().opacity(0.15)
                if let errorMessage {
                    errorRow(errorMessage)
                }
                content
            }
        }
        .frame(width: AppTheme.Sheet.standardWidth, height: AppTheme.Sheet.standardHeight)
    }

    private var header: some View {
        HStack(alignment: headerAlignment) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(scale.font(20, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.textPrimary)
                Text(subtitle)
                    .font(scale.font(12, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(subtitleHelp)
            }
            Spacer()
            Button("Done") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.borderless)
                .font(scale.font(14, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 16)
    }

    private var addButton: some View {
        HStack {
            Button(action: onAdd) {
                Label("Add Folder…", systemImage: "folder.badge.plus")
                    .font(scale.font(13, weight: .semibold))
            }
            .buttonStyle(.bordered)
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    private func errorRow(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(scale.font(12, weight: .semibold))
                .foregroundStyle(AppTheme.warning)
            Text(message)
                .font(scale.font(12, weight: .medium))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(AppTheme.warning.opacity(0.12))
    }

    /// An empty list with an error may just be unreadable, so it does not claim to be empty.
    @ViewBuilder
    private var content: some View {
        if isEmpty, errorMessage != nil {
            Spacer()
        } else if isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    rows()
                }
                .padding(.horizontal, 24)
                .padding(.vertical, listVerticalPadding)
            }
        }
    }
}
