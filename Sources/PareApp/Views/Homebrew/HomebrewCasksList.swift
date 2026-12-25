import SwiftUI
import PareCore

/// The Casks tab.
struct HomebrewCasksList: View {
    @ObservedObject var viewModel: HomebrewManagerViewModel
    let resetToken: String
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Group {
            if viewModel.filteredCasks.isEmpty {
                EmptyStateView(icon: "app.badge", message: "No casks match the current filters")
            } else {
                StableListContainer(resetToken: resetToken) {
                    header
                } content: {
                    ForEach(viewModel.filteredCasks) { cask in
                        CaskRow(
                            cask: cask,
                            isSelected: viewModel.isSelected(cask.id),
                            onToggleSelection: { viewModel.toggleSelection(id: cask.id) },
                            onLeaveHomebrew: {
                                viewModel.requestLeaveHomebrew(cask: cask)
                            },
                            onUninstall: {
                                viewModel.uninstall(cask: cask)
                            }
                        )
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        TableHeaderRow {
            // Matches SelectionControl's width in the rows.
            Spacer().frame(width: 28)
            Text("Token").frame(maxWidth: .infinity, alignment: .leading)
            Text("Version").frame(width: scale.scaled(120), alignment: .leading)
            if scale.sizeClass != .compact {
                Text("App").frame(width: scale.scaled(160), alignment: .leading)
                Text("Installed").frame(width: scale.colDate, alignment: .trailing)
            }
            Text("Last Used").frame(width: scale.colDate, alignment: .trailing)
            Spacer().frame(width: scale.scaled(100))
        }
    }
}

private struct CaskRow: View {
    let cask: BrewCask
    let isSelected: Bool
    let onToggleSelection: () -> Void
    let onLeaveHomebrew: () -> Void
    let onUninstall: () -> Void
    @Environment(\.pareDisplayScale) private var scale
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            SelectionControl(isSelected: isSelected, action: onToggleSelection)
                .frame(width: 28, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(cask.token)
                        .font(scale.rowTitle)
                        .foregroundStyle(cask.isOrphaned ? AppTheme.warning : AppTheme.textPrimary)
                        .lineLimit(1)
                    if cask.isOrphaned {
                        Badge(text: "orphaned", color: AppTheme.warning)
                    }
                    if cask.autoUpdates {
                        Badge(text: "auto", color: AppTheme.accent)
                            .help("Updates itself. If you run brew upgrade --greedy, Leave Homebrew keeps it out of Brew upgrades.")
                    }
                }
                if !cask.upgradeLeftovers.isEmpty {
                    Text("Upgrade not finished. Run \(CaskRepair.command(for: [cask.token]))")
                        .font(scale.font(10, weight: .regular))
                        .foregroundStyle(AppTheme.warning)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else if cask.isOrphaned {
                    Text("App not found")
                        .help("Removed without brew uninstall.")
                        .font(scale.font(10, weight: .regular))
                        .foregroundStyle(AppTheme.warning)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(cask.version)
                .font(scale.rowMono)
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: scale.scaled(120), alignment: .leading)
                .lineLimit(1)

            if scale.sizeClass != .compact {
                Text(cask.isOrphaned ? "—" : (cask.installedAppNames.first ?? "—"))
                    .font(scale.caption)
                    .foregroundStyle(cask.isOrphaned ? AppTheme.textTertiary : AppTheme.textSecondary)
                    .frame(width: scale.scaled(160), alignment: .leading)
                    .lineLimit(1)

                Text(AppDateFormat.shortDay(cask.installDate))
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: scale.colDate, alignment: .trailing)
            }

            // Always retain Last Used as a table column, even in compact windows.
            Text(cask.isOrphaned ? "—" : AppDateFormat.shortDay(cask.lastUsed))
                .font(scale.rowMeta)
                .foregroundStyle(cask.isOrphaned ? AppTheme.warning : (cask.lastUsed == nil ? AppTheme.textTertiary : AppTheme.textSecondary))
                .frame(width: scale.colDate, alignment: .trailing)

            HStack(spacing: 10) {
                if cask.canLeaveHomebrew {
                    Button(action: onLeaveHomebrew) {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                            .foregroundStyle(AppTheme.accent)
                    }
                    .buttonStyle(.borderless)
                    .help("Leave Homebrew — keep \(cask.token) app, stop Brew upgrades")
                    .accessibilityLabel("Leave Homebrew for \(cask.token)")
                }

                Button(action: onUninstall) {
                    HStack(spacing: 4) {
                        Image(systemName: cask.isOrphaned ? "trash.fill" : "trash")
                        if cask.isOrphaned {
                            Text("Clean up")
                                .font(scale.micro)
                        }
                    }
                    .foregroundStyle(AppTheme.warning)
                }
                .buttonStyle(.borderless)
                .help(cask.removesOnlyRecord
                      ? "Remove \(cask.token) from Homebrew records\(cask.removesLoginItems ? " and its login item" : "") (app already deleted)"
                      : "Uninstall \(cask.token)" + (cask.isOrphaned ? "" : " (removes the app)"))
                .accessibilityLabel(cask.isOrphaned ? "Clean up \(cask.token)" : "Uninstall \(cask.token)")
            }
            .frame(width: cask.isOrphaned ? scale.scaled(90) : scale.scaled(100), alignment: .trailing)
            .opacity(isHovered || cask.isOrphaned ? 1 : 0.5)
        }
        .hoverableRow(
            isHovered: $isHovered,
            verticalPadding: scale.space(cask.isOrphaned ? 12 : 10),
            hoverFill: cask.isOrphaned ? AppTheme.warning.opacity(0.12) : AppTheme.Fill.subtle,
            restFill: cask.isOrphaned ? AppTheme.warning.opacity(0.07) : .clear
        )
    }
}
