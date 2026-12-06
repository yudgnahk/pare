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
        var lines: [CleanConfirmationSheet.InfoLine] = [
            .init(
                icon: "checkmark.shield.fill",
                color: AppTheme.success,
                text: "\(viewModel.quickCleanCandidatesCount) file\(viewModel.quickCleanCandidatesCount == 1 ? "" : "s") → Trash · Undo available"
            )
        ]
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
        lines.append(.init(
            icon: "externaldrive",
            color: AppTheme.textSecondary,
            text: "Estimated space: \(viewModel.formattedBytes(viewModel.quickCleanCandidatesBytes))"
        ))

        return .init(
            title: "Quick Clean",
            subtitle: "Safe items only",
            headerIcon: "trash.fill",
            headerTint: AppTheme.success,
            infoLines: lines,
            size: .init(minHeight: 320, idealHeight: 360)
        )
    }

    var deepCleanConfig: CleanConfirmationSheet.Config {
        var lines: [CleanConfirmationSheet.InfoLine] = [
            .init(
                icon: "bolt.fill",
                color: AppTheme.review,
                text: "\(viewModel.deepCleanCandidatesCount) file\(viewModel.deepCleanCandidatesCount == 1 ? "" : "s") (\(viewModel.reviewRiskCandidatesCount) Review) → Trash · Undo available"
            ),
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
        lines.append(.init(
            icon: "externaldrive",
            color: AppTheme.textSecondary,
            text: "Estimated space: \(viewModel.formattedBytes(viewModel.deepCleanCandidatesBytes))"
        ))

        return .init(
            title: "Deep Clean",
            subtitle: "Safe + Review items",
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
    }

    var selectedCleanConfig: CleanConfirmationSheet.Config {
        var lines: [CleanConfirmationSheet.InfoLine] = [
            .init(
                icon: "checkmark.circle",
                color: AppTheme.success,
                text: "\(viewModel.selectedCandidatesCount) item(s) · \(viewModel.formattedBytes(viewModel.selectedCandidatesBytes)) → Trash · Undo available"
            )
        ]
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
            title: "Clean selected",
            subtitle: "Only items you checked",
            headerIcon: "checkmark.circle.fill",
            headerTint: AppTheme.accent,
            infoLines: lines
        )
    }
}
