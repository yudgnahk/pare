import Foundation
import PareCore

// MARK: - Formatting

extension ScanDashboardViewModel {
    func formattedBytes(_ bytes: Int64) -> String {
        ScanReportPresenter.formatBytes(bytes)
    }

    /// "≥ X" or "size unknown" when a member finding's sizing stopped at its deadline.
    func formattedFolderSize(_ row: CategoryFolderRow) -> String {
        ScanReportPresenter.formatFindingSize(bytes: row.totalBytes, isComplete: !row.hasPartialSize)
    }

    func formattedDate(_ date: Date?) -> String {
        date.map(AppDateFormat.dayAndTime) ?? "Unknown"
    }
}
