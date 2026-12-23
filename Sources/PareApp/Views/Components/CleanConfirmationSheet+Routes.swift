import SwiftUI

extension CleanConfirmationSheet.InfoLine {
    /// "Deleted for good" and "Moves to Trash", each only when it applies.
    static func routeLines(for totals: CleanupRouteTotals) -> [CleanConfirmationSheet.InfoLine] {
        [
            totals.freesNowLine.map { Self(icon: "xmark.bin", color: AppTheme.warning, text: $0) },
            totals.movesToTrashLine.map { Self(icon: "trash", color: AppTheme.success, text: $0) },
        ].compactMap { $0 }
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
