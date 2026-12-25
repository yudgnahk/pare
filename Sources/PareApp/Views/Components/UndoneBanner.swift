import SwiftUI

/// The banner after an Undo: what came back, what stayed and why, and a retry while one can help.
struct UndoneBanner: View {
    let title: String
    let detail: String?
    let hasFailures: Bool
    let onRetry: (() -> Void)?
    let onDismiss: () -> Void

    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.runningTaskLabel) private var runningTask

    var body: some View {
        StatusBanner(
            kind: hasFailures ? .error : .warning,
            title: title,
            detail: detail,
            icon: "arrow.uturn.backward.circle.fill",
            onDismiss: onDismiss
        ) {
            if let onRetry {
                Button("Try Again", action: onRetry)
                    .buttonStyle(.borderless)
                    .font(scale.font(13, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                    .waits(for: runningTask)
            }
        }
    }
}
