import SwiftUI
import PareCore

/// The Outdated tab: what Upgrade All takes, then the casks that update themselves.
struct HomebrewOutdatedList: View {
    @ObservedObject var viewModel: HomebrewManagerViewModel
    let resetToken: String
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Group {
            if viewModel.filteredOutdated.isEmpty {
                EmptyStateView(
                    icon: "checkmark.seal",
                    message: viewModel.outdated.isEmpty ? "All packages are up to date" : "No packages match the current search"
                )
            } else {
                StableListContainer(resetToken: resetToken) {
                    header
                } content: {
                    rows(BrewListFiltering.brewManagedOutdated(viewModel.filteredOutdated))
                    let selfUpdating = BrewListFiltering.autoUpdateOutdated(viewModel.filteredOutdated)
                    if !selfUpdating.isEmpty {
                        selfUpdatingHeader
                        rows(selfUpdating)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func rows(_ packages: [BrewOutdatedPackage]) -> some View {
        ForEach(packages) { package in
            OutdatedRow(
                package: package,
                isSelected: viewModel.isSelected(package.id),
                selectionEnabled: !package.pinned,
                onToggleSelection: { viewModel.toggleSelection(id: package.id) },
                onUpgrade: { viewModel.upgrade(package: package) }
            )
        }
    }

    private var selfUpdatingHeader: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Update themselves")
                    .font(scale.font(13, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("Not part of Upgrade All.")
                    .font(scale.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            Spacer()
            if !viewModel.selfUpdatingPackages.isEmpty {
                SecondaryActionButton(
                    title: "Upgrade These (\(viewModel.selfUpdatingPackages.count))",
                    systemImage: "arrow.up.circle",
                    isEnabled: !viewModel.isOperationRunning
                ) { viewModel.requestUpgradeSelfUpdating() }
            }
        }
        .padding(.horizontal, AppTheme.Spacing.lg)
        .padding(.top, scale.space(18))
        .padding(.bottom, scale.space(6))
    }

    private var header: some View {
        TableHeaderRow {
            // Matches SelectionControl's width in the rows.
            Spacer().frame(width: 28)
            Text("Package").frame(maxWidth: .infinity, alignment: .leading)
            Text("Installed").frame(width: scale.scaled(120), alignment: .leading)
            Text("Available").frame(width: scale.scaled(120), alignment: .leading)
            if scale.sizeClass != .compact {
                Text("Type").frame(width: scale.scaled(80), alignment: .center)
            }
            Spacer().frame(width: scale.colActions)
        }
    }
}

private struct OutdatedRow: View {
    let package: BrewOutdatedPackage
    let isSelected: Bool
    var selectionEnabled: Bool = true
    let onToggleSelection: () -> Void
    let onUpgrade: () -> Void
    @Environment(\.pareDisplayScale) private var scale
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            SelectionControl(
                isSelected: isSelected,
                isEnabled: selectionEnabled,
                action: onToggleSelection
            )
                .frame(width: 28, alignment: .leading)
            HStack(spacing: 6) {
                Text(package.name)
                    .font(scale.rowTitle)
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                if package.pinned { Badge(text: "pinned", color: AppTheme.accent) }
                if package.isAutoUpdate { Badge(text: "auto", color: AppTheme.accent) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(package.installedVersions.joined(separator: ", "))
                .font(scale.rowMono)
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: scale.scaled(120), alignment: .leading)
                .lineLimit(1)

            Text(package.currentVersion)
                .font(scale.font(12, weight: .semibold, design: .monospaced))
                .foregroundStyle(AppTheme.warning)
                .frame(width: scale.scaled(120), alignment: .leading)
                .lineLimit(1)

            if scale.sizeClass != .compact {
                Text(package.isFormula ? "formula" : "cask")
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: scale.scaled(80), alignment: .center)
            }

            HStack(spacing: 8) {
                if !package.pinned {
                    Button(action: onUpgrade) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.circle.fill")
                            Text(package.isAutoUpdate ? "Force" : "Upgrade")
                        }
                        .font(scale.micro)
                        .foregroundStyle(package.isAutoUpdate ? AppTheme.warning : AppTheme.success)
                    }
                    .buttonStyle(.borderless)
                    .help(
                        package.isAutoUpdate
                            ? "Force upgrade \(package.name): quit the app first."
                            : "Upgrade \(package.name) to \(package.currentVersion)"
                    )
                } else {
                    Text("Pinned")
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.textSecondary.opacity(0.5))
                }
            }
            .frame(width: scale.colActions, alignment: .trailing)
            .opacity(isHovered ? 1 : 0.7)
        }
        .hoverableRow(isHovered: $isHovered, verticalPadding: scale.space(10))
    }

}
