import SwiftUI

/// Floating bottom bar: what is selected, and the one clean, which opens its Review.
struct CleanActionBar: View {
    @ObservedObject var viewModel: ScanDashboardViewModel
    let onClean: () -> Void

    @Environment(\.pareDisplayScale) private var scale

    private var hasSelection: Bool { viewModel.selectedCandidatesCount > 0 }
    private var actionsEnabled: Bool { viewModel.canRequestCleanup }

    var body: some View {
        HStack(spacing: AppTheme.Spacing.md) {
            selectionSummary
            Spacer(minLength: AppTheme.Spacing.sm)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    selectionMenu
                    cleanButton
                }
                HStack(spacing: 8) {
                    compactMenu
                    cleanButton
                }
            }
        }
        .floatingBar()
        .bottomBar()
    }

    private var subtitle: String {
        if viewModel.isScanning { return "Scanning…" }
        if viewModel.isLabelingCacheActivity { return "Checking recent cache activity…" }
        return viewModel.selectedTotals.actionSubtitle
    }

    private var selectionSummary: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: hasSelection ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(hasSelection ? AppTheme.success : AppTheme.textTertiary)
                Text(viewModel.selectionTitle)
                    .foregroundStyle(AppTheme.textPrimary)
                if let note = viewModel.outsideFilterNote {
                    outsideButton(note)
                }
            }
            .font(scale.font(14, weight: .semibold))
            .lineLimit(1)

            Text(subtitle)
                .font(scale.font(11, weight: .medium))
                .foregroundStyle(AppTheme.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
    }

    /// Changes no tick: it only shows the hidden ones.
    @ViewBuilder
    private func outsideButton(_ note: OutsideFilterNote) -> some View {
        Text("·")
            .foregroundStyle(AppTheme.textTertiary)
            .accessibilityHidden(true)
        Button(note.title) { viewModel.setOwnerFilter(nil) }
            .buttonStyle(.plain)
            .foregroundStyle(AppTheme.accentText)
            .help("Show all")
            .accessibilityLabel(note.accessibilityLabel)
    }

    private var selectionMenu: some View {
        Menu {
            selectionItems
        } label: {
            Label("Select", systemImage: "checklist")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .foregroundStyle(AppTheme.textPrimary)
        .disabled(!actionsEnabled)
        .help("Change which items are selected")
    }

    @ViewBuilder
    private var selectionItems: some View {
        Button("Safe Items") {
            viewModel.collapseBrowserSections()
            viewModel.selectAllSafe()
        }
        Button("Nothing") {
            // Collapse expanded trees first so Clear doesn't re-diff huge views.
            viewModel.collapseBrowserSections()
            viewModel.clearSelection()
        }
    }

    private var compactMenu: some View {
        Menu {
            selectionItems
        } label: {
            Label("Select", systemImage: "checklist")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(!actionsEnabled)
        .help("Change which items are selected")
    }

    /// `PrimaryActionButton` derives "Cleaning…" from the word "Clean".
    private var cleanTitle: String {
        viewModel.isCleaning ? CleanupRouteTotals.empty.actionTitle : viewModel.selectedTotals.actionTitle
    }

    private var cleanButton: some View {
        PrimaryActionButton(
            title: cleanTitle,
            systemImage: viewModel.selectedTotals.icon,
            isLoading: viewModel.isCleaning,
            style: .compact,
            tint: .success,
            // Another task need not be idle to look at the Review; its start waits there.
            isEnabled: hasSelection && actionsEnabled,
            action: onClean
        )
        .help("Selected items only")
    }
}
