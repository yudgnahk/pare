import SwiftUI
import PareCore

/// Each app with its cask, and whether Homebrew would keep, replace or refuse it.
struct AdoptCheckList: View {
    let pending: HomebrewManagerViewModel.PendingConfirmation
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(pending.candidates) { candidate in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(candidate.appName)
                            .font(scale.font(13, weight: .semibold))
                        Image(systemName: "arrow.right")
                            .font(scale.font(10))
                            .foregroundStyle(AppTheme.textSecondary)
                            .accessibilityLabel("as cask")
                        Text(candidate.caskToken)
                            .font(scale.font(12, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    if let verdict = pending.verdicts?[candidate.caskToken] {
                        Text(verdict.line)
                            .font(scale.font(12))
                            .foregroundStyle(color(for: verdict))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if pending.isChecking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking with Homebrew…")
                        .font(scale.font(12))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
        }
    }

    private func color(for verdict: AdoptVerdict) -> Color {
        switch verdict {
        case .sameVersion, .skipped: return AppTheme.textSecondary
        case .mayReplace, .nameOnly, .mayRefuse, .oldHomebrew: return AppTheme.warning
        }
    }
}
