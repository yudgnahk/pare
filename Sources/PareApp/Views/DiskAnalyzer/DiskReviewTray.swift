import SwiftUI
import PareCore

/// The Disk Analyzer's review tray: what is staged, Clear, and Review & Clean, which opens the clean's task screen.
struct DiskReviewTray: View {
    let count: Int
    let totalBytes: Int64
    let reviewRiskCount: Int
    let findings: [ScanFinding]
    let formatBytes: (Int64) -> String
    let onClear: () -> Void
    let onReviewAndClean: () -> Void
    var onRemove: (ScanFinding) -> Void = { _ in }
    var isCleaning = false
    /// Possible only copies the user's folders hold but the tray does not.
    var leftOutNote: String?
    /// Non-nil disables Review & Clean and explains why in its tooltip.
    var blockedReason: String?

    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.runningTaskLabel) private var runningTask

    var body: some View {
        VStack(spacing: 6) {
            if !onlyCopies.isEmpty {
                onlyCopyList
            }
            if !otherFindings.isEmpty {
                findingChips
            }
            if let leftOutNote {
                Text(leftOutNote)
                    .font(scale.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            actionBar
        }
        .padding(.horizontal, AppTheme.Spacing.lg)
        .padding(.vertical, AppTheme.Spacing.sm)
        .background(AppTheme.panelSecondary)
        .overlay(alignment: .top) {
            Rectangle().fill(AppTheme.Hairline.standard).frame(height: 1)
        }
        .bottomBar()
    }

    private static let visibleOnlyCopies = 3

    private var onlyCopies: [ScanFinding] { findings.filter(\.mayBeOnlyCopy) }
    private var otherFindings: [ScanFinding] { findings.filter { !$0.mayBeOnlyCopy } }

    /// One line each, so no warning hides past the edge of the chip row.
    @ViewBuilder
    private var onlyCopyList: some View {
        let list = VStack(alignment: .leading, spacing: 6) {
            ForEach(onlyCopies, id: \.path, content: findingChip)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if onlyCopies.count > Self.visibleOnlyCopies {
            ScrollView { list }.frame(height: 84)
        } else {
            list
        }
    }

    private var findingChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(otherFindings, id: \.path, content: findingChip)
            }
        }
    }

    private func findingChip(_ finding: ScanFinding) -> some View {
        let warning = finding.onlyCopyWarning
        let title = warning ?? URL(fileURLWithPath: finding.path).lastPathComponent
        return HStack(spacing: 6) {
            if warning != nil {
                Image(systemName: "exclamationmark.shield")
                    .font(scale.font(11, weight: .semibold))
                    .foregroundStyle(AppTheme.review)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(scale.font(11, weight: .medium))
                .lineLimit(1)
                .help(finding.path)
            Button { onRemove(finding) } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(scale.font(11))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .buttonStyle(.plain)
            .disabled(isCleaning)
            .help("Remove from Review")
            .accessibilityLabel("Remove \(title) from Review")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(warning == nil ? AppTheme.Fill.subtle : AppTheme.review.opacity(0.12), in: Capsule())
    }

    private var actionBar: some View {
        HStack(spacing: AppTheme.Spacing.md) {
            Image(systemName: "tray.full.fill")
                .font(scale.font(14, weight: .semibold))
                .foregroundStyle(AppTheme.accent)

            Text(summary)
                .font(scale.caption)
                .foregroundStyle(AppTheme.textSecondary)

            if let blockedReason {
                Text(blockedReason)
                    .font(scale.caption)
                    .foregroundStyle(AppTheme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: AppTheme.Spacing.sm)

            SecondaryActionButton(title: "Clear", systemImage: "xmark", isEnabled: !isCleaning, action: onClear)
            SecondaryActionButton(
                title: "Review & Clean",
                systemImage: "checkmark.circle.fill",
                role: reviewRiskCount > 0 ? .destructive : .accent,
                isEnabled: !isCleaning && blockedReason == nil && runningTask == nil,
                action: onReviewAndClean
            )
            .waits(for: runningTask, help: blockedReason ?? "Check the staged findings first")
        }
    }

    private var summary: String {
        let itemWord = count == 1 ? "item" : "items"
        var text = "Review: \(count) \(itemWord) · \(formatBytes(totalBytes))"
        if reviewRiskCount > 0 {
            text += " · \(reviewRiskCount) Review"
        }
        return text
    }
}

#if DEBUG
struct DiskReviewTray_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            DiskReviewTray(
                count: 3,
                totalBytes: 1_200_000_000,
                reviewRiskCount: 0,
                findings: [],
                formatBytes: { "\($0 / 1_000_000) MB" },
                onClear: {},
                onReviewAndClean: {}
            )
            .environment(\.colorScheme, .light)
            .previewDisplayName("Light")

            DiskReviewTray(
                count: 5,
                totalBytes: 2_400_000_000,
                reviewRiskCount: 2,
                findings: [],
                formatBytes: { "\($0 / 1_000_000) MB" },
                onClear: {},
                onReviewAndClean: {}
            )
            .environment(\.colorScheme, .dark)
            .previewDisplayName("Dark — review risk")
        }
        .frame(width: 640)
    }
}
#endif
