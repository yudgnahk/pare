import AppKit
import PareCore
import SwiftUI

/// One leftover: what it is, where it is, its size and why it is held, with Finder on rows that stay.
struct UninstallPathLine: View {
    let title: String
    let path: String
    let note: String?
    var noteColor: Color = AppTheme.warning
    var sizeBytes: Int64 = 0
    var showsFinder = false
    /// True where the path is what the user decides on; it is then never cut.
    var wrapsPath = false

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title)
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                        .fixedSize()
                    if let note {
                        Text(note)
                            .font(scale.rowMeta)
                            .foregroundStyle(noteColor)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(note)
                    }
                }
                Text(path)
                    .font(scale.logMono)
                    .foregroundStyle(AppTheme.textTertiary)
                    .lineLimit(wrapsPath ? nil : 1)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: wrapsPath)
                    .help(path)
            }
            Spacer(minLength: 8)
            if sizeBytes > 0 {
                Text(ScanReportPresenter.formatExactBytes(sizeBytes))
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            if showsFinder {
                IconActionButton(systemImage: "folder", help: "Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            }
        }
    }
}
