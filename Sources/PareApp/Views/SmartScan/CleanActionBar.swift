import SwiftUI

/// Floating bottom bar that owns every clean action; each one still opens its confirmation sheet.
struct CleanActionBar: View {
    @ObservedObject var viewModel: ScanDashboardViewModel

    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.isSnapshotRendering) private var isSnapshotRendering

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
        .padding(.horizontal, scale.space(AppTheme.Spacing.lg))
        .padding(.vertical, scale.space(AppTheme.Spacing.md))
        .background(barBackground)
        .shadow(color: AppTheme.Shadow.card.opacity(AppTheme.Elevation.floating.opacity), radius: AppTheme.Elevation.floating.radius, y: AppTheme.Elevation.floating.y)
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
                Text(hasSelection ? "\(viewModel.selectedCandidatesCount) selected" : "Nothing selected")
                    .foregroundStyle(AppTheme.textPrimary)
                if hasSelection {
                    CountingBytesText(bytes: viewModel.selectedCandidatesBytes, font: scale.font(14, weight: .bold, design: .rounded), color: AppTheme.textPrimary)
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
        Button("Select All Safe Items") {
            viewModel.collapseBrowserSections()
            viewModel.selectAllSafe()
        }
        Button("Clear Selection") {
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

    private var hasBulkClean: Bool {
        viewModel.quickCleanCandidatesCount > 0 || viewModel.reviewRiskCandidatesCount > 0
    }

    /// `PrimaryActionButton` derives "Cleaning…" from the word "Clean".
    private var cleanTitle: String {
        viewModel.isCleaning ? CleanupRouteTotals.empty.actionTitle : viewModel.selectedTotals.actionTitle
    }

    /// The selection's clean, with the Quick and Deep bulk cleans one click away; each opens its sheet.
    private var cleanButton: some View {
        HStack(spacing: 4) {
            PrimaryActionButton(
                title: cleanTitle,
                systemImage: viewModel.selectedTotals.icon,
                isLoading: viewModel.isCleaning,
                style: .compact,
                tint: .success,
                isEnabled: hasSelection && actionsEnabled
            ) {
                viewModel.requestCleanSelected()
            }
            .help("Selected items only")
            if hasBulkClean {
                bulkCleanMenu
            }
        }
    }

    private var bulkCleanMenu: some View {
        Menu {
            if viewModel.quickCleanCandidatesCount > 0 {
                Button("Quick Clean: All Safe Items…") { viewModel.requestQuickClean() }
            }
            if viewModel.reviewRiskCandidatesCount > 0 {
                Button("Deep Clean: Safe + Review…", role: .destructive) { viewModel.requestDeepClean() }
            }
        } label: {
            Image(systemName: "chevron.down")
                .font(scale.font(11, weight: .bold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.horizontal, scale.space(8))
        .frame(minHeight: scale.space(AppTheme.Control.secondaryHeight))
        .background(Capsule(style: .continuous).fill(AppTheme.Fill.control))
        .overlay(Capsule(style: .continuous).strokeBorder(AppTheme.Hairline.strong, lineWidth: 1))
        .disabled(!actionsEnabled)
        .help("Quick Clean or Deep Clean, even unticked items")
        .accessibilityLabel("More clean options")
    }

    @ViewBuilder
    private var barBackground: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.hero, style: .continuous)
        ZStack {
            if isSnapshotRendering {
                shape.fill(AppTheme.panel)
            } else {
                shape.fill(.regularMaterial)
                shape.fill(AppTheme.cardFill.opacity(0.55))
            }
            shape.strokeBorder(AppTheme.Hairline.strong, lineWidth: 1)
        }
    }
}
