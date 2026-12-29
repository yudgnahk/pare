import PareCore
import SwiftUI

/// What an Undo could not put back for one app, each with its reason.
struct UninstallUndoLines: View {
    private static let listed = 3

    let undone: UninstallUndoSummary

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        if !undone.failures.isEmpty {
            VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
                Text("NOT PUT BACK")
                    .font(scale.eyebrow)
                    .foregroundStyle(AppTheme.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(undone.failures.prefix(Self.listed), id: \.path) { failure in
                    line(failure)
                }
                if undone.failures.count > Self.listed {
                    Text("\(undone.failures.count - Self.listed) more in History.")
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .padding(.leading, scale.space(26))
        }
    }
}

extension UninstallUndoLines {
    /// The reason wraps; the path may be cut.
    private func line(_ failure: RestoreFailure) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(failure.message)
                .font(scale.rowMeta)
                .foregroundStyle(AppTheme.warning)
                .fixedSize(horizontal: false, vertical: true)
            Text(failure.path)
                .font(scale.logMono)
                .foregroundStyle(AppTheme.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(failure.path)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The bar of Progress: by finished apps when there are several, else without an amount.
struct UninstallProgressBar: View {
    let done: Int
    let total: Int
    let label: String

    var body: some View {
        Group {
            if total > 1 {
                ProgressView(value: Double(min(done, total)), total: Double(total))
            } else {
                ProgressView()
            }
        }
        .progressViewStyle(.linear)
        .tint(AppTheme.accent)
        .accessibilityLabel(label)
    }
}
