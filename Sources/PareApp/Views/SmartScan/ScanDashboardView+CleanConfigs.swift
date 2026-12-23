import SwiftUI
import PareCore

// MARK: - Clean confirmation copy

/// Shared heads-up when a clean is large enough that Spotlight may busy-update
/// (incremental FSEvents work — not a full index wipe).
private enum CleanConfirmationSpotlightWarning {
    static let message =
        "Spotlight may reindex for a while."
}

// MARK: - Clean confirmation configs

extension ScanDashboardView {
    var quickCleanConfig: CleanConfirmationSheet.Config {
        let totals = viewModel.cleanTotals(for: .quick)
        var lines = CleanConfirmationSheet.InfoLine.routeLines(for: totals)
        if let notice = viewModel.heldOutHotNotice(includeReview: false) {
            lines.append(.init(icon: "clock.arrow.circlepath", color: AppTheme.textSecondary, text: notice))
        }
        if let notice = viewModel.heldOutProjectNotice(includeReview: false) {
            lines.append(.init(icon: "clock.arrow.circlepath", color: AppTheme.textSecondary, text: notice))
        }
        if viewModel.quickCleanMayTriggerSpotlightWork {
            lines.append(.init(
                icon: "magnifyingglass",
                color: AppTheme.warning,
                text: CleanConfirmationSpotlightWarning.message
            ))
        }

        return .init(
            title: "Quick Clean",
            subtitle: "\(Self.itemCount(totals.count)), Safe only",
            headerIcon: "checkmark.shield.fill",
            headerTint: AppTheme.success,
            infoLines: lines,
            size: .init(minHeight: 320, idealHeight: 360)
        )
        .confirming(totals)
    }

    var deepCleanConfig: CleanConfirmationSheet.Config {
        let totals = viewModel.cleanTotals(for: .deep)
        let notes: [CleanConfirmationSheet.InfoLine] = [
            .init(
                icon: "checklist",
                color: AppTheme.review,
                text: viewModel.heldOutHotCount(includeReview: true) + viewModel.heldOutProjectCount(includeReview: true) > 0
                    ? "Every Safe and Review item, even unticked ones, except recent caches and builds."
                    : "Every Safe and Review item, even unticked ones."
            ),
            .init(
                icon: "exclamationmark.shield",
                color: AppTheme.warning,
                text: "Advanced items are never cleaned."
            )
        ]
        var lines = CleanConfirmationSheet.InfoLine.routeLines(for: totals) + notes
        if let notice = viewModel.heldOutHotNotice(includeReview: true) {
            lines.append(.init(icon: "clock.arrow.circlepath", color: AppTheme.textSecondary, text: notice))
        }
        if let notice = viewModel.heldOutProjectNotice(includeReview: true) {
            lines.append(.init(icon: "clock.arrow.circlepath", color: AppTheme.textSecondary, text: notice))
        }
        if viewModel.deepCleanMayTriggerSpotlightWork {
            lines.append(.init(
                icon: "magnifyingglass",
                color: AppTheme.warning,
                text: CleanConfirmationSpotlightWarning.message
            ))
        }

        return .init(
            title: "Deep Clean",
            subtitle: "\(Self.itemCount(totals.count)), \(viewModel.reviewRiskCandidatesCount) Review",
            subtitleColor: AppTheme.review,
            headerIcon: "bolt.fill",
            headerTint: AppTheme.review,
            warningText: "Includes Review items. Check them first.",
            infoLines: lines,
            confirmTint: AppTheme.review,
            confirmForeground: AppTheme.onAccent,
            size: .init(
                minWidth: 420,
                idealWidth: 480,
                maxWidth: AppTheme.Sheet.wideWidth,
                minHeight: 380,
                idealHeight: 420,
                maxHeight: 560
            )
        )
        .confirming(totals)
    }

    var selectedCleanConfig: CleanConfirmationSheet.Config {
        let totals = viewModel.cleanTotals(for: .selected)
        var lines = CleanConfirmationSheet.InfoLine.routeLines(for: totals)
        if viewModel.selectedReviewCount > 0 {
            lines.append(.init(
                icon: "exclamationmark.triangle",
                color: AppTheme.warning,
                text: "\(viewModel.selectedReviewCount) Review item(s) (may include site data)"
            ))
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
            subtitle: "\(Self.itemCount(totals.count)) you ticked",
            headerIcon: "checkmark.circle.fill",
            headerTint: AppTheme.accent,
            infoLines: lines
        )
        .confirming(totals)
    }

    private static func itemCount(_ count: Int) -> String {
        "\(count) item\(count == 1 ? "" : "s")"
    }
}
