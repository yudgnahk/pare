import SwiftUI
import PareCore

/// The Formulae tab.
struct HomebrewFormulaeList: View {
    @ObservedObject var viewModel: HomebrewManagerViewModel
    let resetToken: String
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Group {
            if viewModel.filteredFormulae.isEmpty {
                EmptyStateView(icon: "shippingbox", message: "No formulae match the current filters")
            } else {
                StableListContainer(resetToken: resetToken) {
                    header
                } content: {
                    ForEach(viewModel.filteredFormulae) { formula in
                        FormulaRow(
                            formula: formula,
                            isSelected: viewModel.isSelected(formula.id),
                            onToggleSelection: { viewModel.toggleSelection(id: formula.id) }
                        ) {
                            viewModel.uninstall(formula: formula)
                        }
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
            Text("Name").frame(maxWidth: .infinity, alignment: .leading)
            Text("Version").frame(width: scale.scaled(100), alignment: .leading)
            Text("Size").frame(width: scale.colSize, alignment: .trailing)
            if scale.sizeClass != .compact {
                Text("Installed").frame(width: scale.colDate, alignment: .trailing)
                Text("Requested").frame(width: scale.scaled(90), alignment: .center)
            }
            Spacer().frame(width: scale.scaled(50))
        }
    }
}

private struct FormulaRow: View {
    let formula: BrewFormula
    let isSelected: Bool
    let onToggleSelection: () -> Void
    let onUninstall: () -> Void
    @Environment(\.pareDisplayScale) private var scale
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            SelectionControl(isSelected: isSelected, action: onToggleSelection)
                .frame(width: 28, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(formula.name)
                        .font(scale.rowTitle)
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    if formula.pinned { Badge(text: "pinned", color: AppTheme.accent) }
                }
                if !formula.desc.isEmpty {
                    Text(formula.desc)
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.textTertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(formula.version)
                .font(scale.rowMono)
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: scale.scaled(100), alignment: .leading)
                .lineLimit(1)

            Text(formula.sizeBytes > 0
                ? ScanReportPresenter.formatExactBytes(formula.sizeBytes)
                : "—")
                .font(scale.font(12, weight: .semibold, design: .rounded))
                .foregroundStyle(formula.sizeBytes > 100_000_000 ? AppTheme.warmText : AppTheme.textPrimary)
                .frame(width: scale.colSize, alignment: .trailing)

            if scale.sizeClass != .compact {
                Text(AppDateFormat.shortDay(formula.installDate))
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: scale.colDate, alignment: .trailing)

                Image(systemName: formula.installedOnRequest ? "checkmark" : "minus")
                    .font(scale.rowMeta)
                    .foregroundStyle(formula.installedOnRequest ? AppTheme.success : AppTheme.textTertiary)
                    .frame(width: scale.scaled(90), alignment: .center)
            }

            Button(action: onUninstall) {
                Image(systemName: "trash")
                    .foregroundStyle(AppTheme.review)
            }
            .buttonStyle(.borderless)
            .help("Uninstall \(formula.name)")
            .accessibilityLabel("Uninstall \(formula.name)")
            .frame(width: scale.scaled(50), alignment: .trailing)
            .opacity(isHovered ? 1 : 0.5)
        }
        .hoverableRow(isHovered: $isHovered, verticalPadding: scale.space(10))
    }
}
