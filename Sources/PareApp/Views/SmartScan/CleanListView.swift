import SwiftUI
import PareCore

/// Smart Scan results by clean category, narrowed by owner chips. No animation on this tree.
struct CleanListView: View {
    @ObservedObject var viewModel: ScanDashboardViewModel
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        if viewModel.cleanRows.isEmpty {
            Text("Nothing to clean.")
                .font(scale.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .padding(.vertical, 4)
        } else {
            // Wider than any gap inside a section, so a header never reads as the last row of the one above.
            VStack(alignment: .leading, spacing: AppTheme.Spacing.lg) {
                if viewModel.showsOwnerChips { OwnerChipsBar(viewModel: viewModel) }
                ForEach(viewModel.cleanSections) { section in
                    CleanSectionView(viewModel: viewModel, section: section)
                        .id(Self.sectionID(section.group))
                }
            }
        }
    }

    /// Scroll target of one category.
    static func sectionID(_ group: CleanCategory) -> String { ScanDashboardViewModel.expansionId(group) }

    static func emptyMessage(grouped: Bool) -> String {
        grouped
            ? "Start a scan to see what you can clean."
            : "Start a scan to browse reclaimable storage by category."
    }
}

#if DEBUG
struct CleanListView_Previews: PreviewProvider {
    static var previews: some View {
        CleanListView(viewModel: makeModel())
            .padding(24)
            .frame(width: 760)
            .background(AppTheme.base)
    }

    @MainActor
    private static func makeModel() -> ScanDashboardViewModel {
        let model = ScanDashboardViewModel()
        model.applySnapshotResults(SnapshotFixtures.scanReport, owners: SnapshotFixtures.ownerInputs)
        return model
    }
}
#endif
