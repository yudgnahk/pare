import SwiftUI
import PareCore

struct AppManagerMetricsRow: View {
    @ObservedObject var viewModel: AppManagerViewModel
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        HStack(spacing: 12) {
            metricChip(
                label: "\(viewModel.listedApps.count)",
                sub: "apps",
                color: AppTheme.accent
            )
            metricChip(
                label: ScanReportPresenter.formatExactBytes(viewModel.totalSizeBytes),
                sub: "total",
                color: AppTheme.textSecondary
            )
            if viewModel.checkingUpdates {
                metricChip(label: "Checking…", sub: "for updates", color: AppTheme.warning)
            } else if viewModel.outdatedCount > 0 {
                metricChip(
                    label: "\(viewModel.outdatedCount)",
                    sub: viewModel.outdatedCount == 1 ? "update available" : "updates available",
                    color: AppTheme.warning
                )
            }
            if let last = viewModel.lastUninstall {
                metricChip(
                    label: last.undoSaved
                        ? "\(last.trashedItems) trashed\(last.problems > 0 ? ", \(last.problems) failed" : "")"
                        : "Undo could not be fully saved",
                    sub: "last uninstall",
                    color: last.problems > 0 || !last.undoSaved ? AppTheme.review : AppTheme.success
                )
            }
            Spacer(minLength: 0)
        }
    }

    private func metricChip(label: String, sub: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(scale.chip)
                .foregroundStyle(color)
            Text(sub)
                .font(scale.chipSub)
                .foregroundStyle(AppTheme.textSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.row, style: .continuous))
    }
}
