import SwiftUI
import PareCore

extension CleanConfirmationSheet.InfoLine {
    /// "Deleted for good" and "Moves to Trash", each only when it applies.
    static func routeLines(for totals: CleanupRouteTotals) -> [CleanConfirmationSheet.InfoLine] {
        [
            totals.freesNowLine.map { Self(icon: "xmark.bin", color: AppTheme.warning, text: $0) },
            totals.movesToTrashLine.map { Self(icon: "trash", color: AppTheme.success, text: $0) },
        ].compactMap { $0 }
    }

    /// One warning per possible only copy among `findings`.
    static func onlyCopyLines(for findings: [ScanFinding]) -> [CleanConfirmationSheet.InfoLine] {
        findings.compactMap(\.onlyCopyWarning).map {
            Self(icon: "exclamationmark.shield", color: AppTheme.review, text: $0)
        }
    }
}

extension CleanConfirmationSheet.CategoryLine {
    /// Site data carries its warning here, so no other category is blamed for signing the user out.
    @MainActor
    init(_ total: CategoryTotal) {
        let style = CleanSectionView.iconStyle(total.group)
        self.init(
            id: total.group, icon: style.symbol, color: style.tint,
            title: ScanDashboardViewModel.cleanTitle(total.group),
            note: total.group == .siteData ? ScanDashboardViewModel.cleanSubtitle(.siteData) : nil,
            sizeText: ScanReportPresenter.formatFindingSize(bytes: total.part.bytes, isComplete: total.part.isSizeComplete)
        )
    }
}

extension CleanConfirmationSheet.Config {
    /// A copy whose confirm button says what `totals` will do.
    func confirming(_ totals: CleanupRouteTotals) -> Self {
        var copy = self
        copy.confirmTitle = totals.confirmTitle
        copy.confirmIcon = totals.icon
        return copy
    }
}
