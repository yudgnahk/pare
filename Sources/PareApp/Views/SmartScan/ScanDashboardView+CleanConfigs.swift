import SwiftUI
import PareCore

// MARK: - Clean confirmation copy

/// Shared heads-up when a clean is large enough that Spotlight may busy-update
/// (incremental FSEvents work — not a full index wipe).
private enum CleanConfirmationSpotlightWarning {
    static let message =
        "Spotlight may reindex."
}

// MARK: - Clean confirmation configs

extension ScanDashboardView {
    var selectedCleanConfig: CleanConfirmationSheet.Config {
        let totals = viewModel.cleanTotals(for: .selected)
        var lines = CleanConfirmationSheet.InfoLine.onlyCopyLines(for: viewModel.selectedOnlyCopies)
            + CleanConfirmationSheet.InfoLine.routeLines(for: totals)
        if let notice = viewModel.selectedReviewNotice {
            lines.append(.init(icon: "exclamationmark.triangle", color: AppTheme.warning, text: notice))
        }
        if let notice = viewModel.hotSelectionNotice {
            lines.append(.init(icon: "arrow.clockwise", color: AppTheme.warning, text: notice))
        }
        if viewModel.selectedCleanMayTriggerSpotlightWork {
            lines.append(.init(
                icon: "magnifyingglass",
                color: AppTheme.warning,
                text: CleanConfirmationSpotlightWarning.message
            ))
        }

        return .init(
            title: "Clean Selected",
            subtitle: "\(Self.itemCount(totals.count)) selected",
            headerIcon: "checkmark.circle.fill",
            headerTint: AppTheme.accent,
            infoLines: lines,
            categories: categoryLines(for: .selected)
        )
        .confirming(totals)
    }

    private func categoryLines(for kind: PendingCleanup) -> [CleanConfirmationSheet.CategoryLine] {
        viewModel.categoryTotals(for: kind).map(CleanConfirmationSheet.CategoryLine.init)
    }

    private static func itemCount(_ count: Int) -> String {
        "\(count) item\(count == 1 ? "" : "s")"
    }
}
