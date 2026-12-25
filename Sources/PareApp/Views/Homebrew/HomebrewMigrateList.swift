import SwiftUI
import PareCore

/// The Adopt tab: apps installed outside Homebrew that a cask exists for.
struct HomebrewMigrateList: View {
    @ObservedObject var viewModel: HomebrewManagerViewModel
    let resetToken: String
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Group {
            if viewModel.isLoadingMigrationCandidates && viewModel.migrationCandidates.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Looking for apps to adopt…")
                        .font(.system(size: 12))
                        .foregroundColor(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.migrationCandidates.isEmpty && viewModel.loadState == .loaded {
                EmptyStateView(
                    icon: "checkmark.circle",
                    message: "Nothing to adopt."
                )
            } else if viewModel.filteredMigrationCandidates.isEmpty {
                EmptyStateView(icon: "magnifyingglass", message: "No candidates match the current search")
            } else {
                VStack(spacing: 0) {
                    explainer
                    StableListContainer(resetToken: resetToken) {
                        EmptyView()
                    } content: {
                        ForEach(viewModel.filteredMigrationCandidates) { candidate in
                            MigrateCandidateRow(
                                candidate: candidate,
                                isSelected: viewModel.isSelected(candidate.id),
                                onToggleSelection: { viewModel.toggleSelection(id: candidate.id) }
                            ) {
                                viewModel.migrate(candidate: candidate)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var explainer: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle")
                .foregroundStyle(AppTheme.accent)
            Text("Installed outside Homebrew; a cask exists.")
                .font(scale.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
        .padding(.vertical, 10)
    }
}

private struct MigrateCandidateRow: View {
    let candidate: MigrationCandidate
    let isSelected: Bool
    let onToggleSelection: () -> Void
    let onMigrate: () -> Void
    @Environment(\.pareDisplayScale) private var scale
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            SelectionControl(isSelected: isSelected, action: onToggleSelection)
                .frame(width: 28, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.appName)
                    .font(scale.rowTitle)
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                if let bid = candidate.bundleID {
                    Text(bid)
                        .font(scale.font(10, weight: .regular, design: .monospaced))
                        .foregroundStyle(AppTheme.textTertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(candidate.caskToken)
                .font(scale.rowMono)
                .foregroundStyle(AppTheme.accent)
                .frame(width: scale.scaled(160), alignment: .leading)
                .lineLimit(1)

            if scale.sizeClass != .compact {
                Text(candidate.currentPath)
                    .font(scale.font(10, weight: .regular, design: .monospaced))
                    .foregroundStyle(AppTheme.textTertiary)
                    .frame(maxWidth: scale.scaled(260), alignment: .leading)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Button(action: onMigrate) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.circle.fill")
                    Text("Adopt")
                }
                .font(scale.micro)
                .foregroundStyle(AppTheme.success)
            }
            .buttonStyle(.borderless)
            .help(candidate.adoptCommand)
            .frame(width: scale.colActions, alignment: .trailing)
        }
        .hoverableRow(isHovered: $isHovered, verticalPadding: scale.space(10))
    }
}
