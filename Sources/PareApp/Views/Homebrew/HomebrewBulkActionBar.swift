import SwiftUI

/// What the ticked rows of the open tab add up to, and the action for them.
struct HomebrewBulkActionBar: View {
    @ObservedObject var viewModel: HomebrewManagerViewModel
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        HStack(spacing: 10) {
            Text(selectionSummaryLabel)
                .font(scale.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
            Button("Select All Visible") { viewModel.selectAllVisible() }
                .buttonStyle(.borderless)
                .font(scale.caption)
                .foregroundStyle(AppTheme.accent)
            Button("Clear Selection") { viewModel.clearSelection() }
                .buttonStyle(.borderless)
                .font(scale.caption)
                .foregroundStyle(AppTheme.accent)
            Spacer()
            Button(bulkActionTitle) { viewModel.requestBulkAction() }
                .buttonStyle(.borderedProminent)
                .tint(bulkActionTint)
                .disabled(viewModel.actionableSelectedCount == 0 || viewModel.isOperationRunning)
        }
        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
        .padding(.vertical, 8)
        .background(AppTheme.Fill.subtle)
        .bottomBar()
    }

    private var selectionSummaryLabel: String {
        let selected = viewModel.selectedCount
        let actionable = viewModel.actionableSelectedCount
        if viewModel.selectedTab == .outdated, selected > actionable {
            return "\(selected) selected (\(actionable) upgradeable)"
        }
        return "\(selected) selected"
    }

    private var bulkActionTitle: String {
        switch viewModel.selectedTab {
        case .formulae, .casks: return "Uninstall Selected"
        case .outdated: return "Upgrade Selected"
        case .migrate: return "Adopt Selected"
        }
    }

    private var bulkActionTint: Color {
        switch viewModel.selectedTab {
        case .formulae, .casks: return AppTheme.warning
        case .outdated: return AppTheme.success
        case .migrate: return AppTheme.success
        }
    }
}
