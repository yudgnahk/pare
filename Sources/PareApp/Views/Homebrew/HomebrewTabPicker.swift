import SwiftUI
import PareCore

/// Not a segmented `Picker`: NSSegmentedControl grabs key focus and swallows what is typed in the search field.
struct HomebrewTabPicker: View {
    @ObservedObject var viewModel: HomebrewManagerViewModel
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        // Single-row scroll keeps chrome height fixed on narrow windows.
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(HomebrewManagerViewModel.Tab.allCases, id: \.self) { tab in
                    Button { viewModel.selectedTab = tab } label: {
                        Text(tabLabel(tab))
                            .font(scale.caption)
                            .lineLimit(1)
                            .foregroundStyle(
                                viewModel.selectedTab == tab
                                    ? AppTheme.textPrimary
                                    : AppTheme.textSecondary
                            )
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                viewModel.selectedTab == tab
                                    ? AppTheme.Fill.selected
                                    : Color.clear,
                                in: RoundedRectangle(cornerRadius: AppTheme.Radius.chipCompact, style: .continuous)
                            )
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(3)
        }
        .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.row, style: .continuous))
    }

    private func tabLabel(_ tab: HomebrewManagerViewModel.Tab) -> String {
        switch tab {
        case .formulae: return "Formulae (\(viewModel.formulae.count))"
        case .casks:
            let orphaned = viewModel.casks.filter(\.isOrphaned).count
            return orphaned > 0
                ? "Casks (\(viewModel.casks.count), \(orphaned) orphaned)"
                : "Casks (\(viewModel.casks.count))"
        case .outdated:
            let n = viewModel.outdated.count
            return n > 0 ? "Outdated (\(n))" : "Outdated"
        case .migrate:
            let n = viewModel.migrationCandidates.count
            return n > 0 ? "Adopt (\(n))" : "Adopt"
        }
    }
}
