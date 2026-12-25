import SwiftUI

/// The apps Homebrew takes over and the ones it leaves, each with what Homebrew said, then the exact commands.
struct BrewAdoptReview: View {
    let text: BrewAdoptReviewText

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        if !text.takesOver.isEmpty { group(BrewAdoptReviewText.takesOverTitle, text.takesOver) }
        if !text.stays.isEmpty { group(BrewAdoptReviewText.staysTitle, text.stays) }
        if !text.commands.isEmpty { BrewCommandBlock(commands: text.commands) }
    }

    private func group(_ title: String, _ rows: [BrewAdoptReviewText.Row]) -> some View {
        TaskGroupCard(title: title, count: rows.count) {
            ForEach(rows) { row($0) }
        }
    }

    private func row(_ row: BrewAdoptReviewText.Row) -> some View {
        HStack(alignment: .top, spacing: scale.space(10)) {
            BrewCaskIcon(path: row.appPath, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(row.name)
                        .font(scale.rowTitle)
                        .foregroundStyle(AppTheme.textPrimary)
                    Image(systemName: "arrow.right")
                        .font(scale.font(10))
                        .foregroundStyle(AppTheme.textSecondary)
                        .accessibilityLabel("as cask")
                    Text(row.id)
                        .font(scale.logMono)
                        .foregroundStyle(AppTheme.textSecondary)
                        .textSelection(.enabled)
                }
                if let line = row.line { verdict(line, isWarning: row.isWarning) }
            }
            Spacer(minLength: 8)
            if row.isChecking {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(BrewAdoptReviewText.checking)
            }
        }
    }

    /// A warning is never cut and never folded away.
    private func verdict(_ line: String, isWarning: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if isWarning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(scale.font(10))
                    .accessibilityLabel("Warning")
            }
            Text(line)
                .font(scale.rowMeta)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(isWarning ? AppTheme.warning : AppTheme.textSecondary)
    }
}
