import PareCore
import SwiftUI

/// The "you just freed X" moment: drawn check ring, counting total, one-shot sparkle burst, Undo, Open Trash.
struct CleanResultCard: View {
    let outcome: CleanupOutcome
    let canUndo: Bool
    let onUndo: () -> Void
    let onOpenTrash: () -> Void
    var historySaveFailed = false
    /// Estimate next to the measured free-space gain, when the cleanup was measured.
    var reclaim: ReclaimSummary?
    let onDismiss: () -> Void

    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.runningTaskLabel) private var runningTask
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var celebrated = false

    var body: some View {
        GlassCard(padding: scale.space(AppTheme.Spacing.xl), cornerRadius: AppTheme.Radius.hero) {
            HStack(alignment: .center, spacing: scale.space(AppTheme.Spacing.xl)) {
                badge
                VStack(alignment: .leading, spacing: 6) {
                    Text(outcome.eyebrow)
                        .font(scale.eyebrow)
                        .tracking(1.1)
                        .foregroundStyle(tint)
                    headline
                    ForEach(outcome.detailLines, id: \.self) { line in
                        Text(line)
                            .font(scale.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !outcome.skipLines.isEmpty { SkipReasonList(lines: outcome.skipLines) }
                    if historySaveFailed {
                        Text(CleanupOutcome.historyWarning(canUndo: canUndo))
                            .font(scale.caption)
                            .foregroundStyle(AppTheme.warning)
                    }
                    if let reclaim, reclaim.measuredBytes != nil {
                        ReclaimSummaryText(summary: reclaim)
                    }
                    // Below the text: beside it, the smallest window has no room for the headline.
                    if canUndo || outcome.hasItemsInTrash { actions.padding(.top, 6) }
                }
                Spacer(minLength: 0)
            }
            .overlay(alignment: .topTrailing) {
                IconActionButton(systemImage: "xmark", help: "Dismiss", action: onDismiss)
            }
        }
        .background(successGlow)
        .onAppear {
            MotionPolicy.perform(AppTheme.Motion.gentle, reduceMotion: reduceMotion) { celebrated = true }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var headline: some View {
        if let headline = outcome.headline {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                CountingBytesText(bytes: headline.bytes, font: scale.display)
                Text(headline.label)
                    .font(scale.font(20, weight: .semibold, design: .rounded))
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .lineLimit(1)
        } else {
            Text(outcome.emptyHeadline)
                .font(scale.sheetTitle)
                .foregroundStyle(AppTheme.textPrimary)
        }
    }

    private var tint: Color {
        switch outcome.completion {
        case .complete: return AppTheme.success
        case .unfinished: return AppTheme.warning
        case .nothing: return AppTheme.textSecondary
        }
    }

    private var badgeIcon: String {
        switch outcome.completion {
        case .complete: return "checkmark"
        case .unfinished: return "exclamationmark"
        case .nothing: return "minus"
        }
    }

    private var badge: some View {
        let size = scale.space(84)
        return ZStack {
            if !reduceMotion, outcome.completion == .complete {
                SparkleBurst(active: celebrated, radius: size * 0.78)
            }
            Circle()
                .fill(tint.opacity(0.14))
            Circle()
                .trim(from: 0, to: celebrated ? 1 : 0)
                .stroke(tint, style: StrokeStyle(lineWidth: scale.space(5), lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(scale.space(5))
            Image(systemName: badgeIcon)
                .font(scale.font(30, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .scaleEffect(celebrated ? 1 : 0.4)
                .opacity(celebrated ? 1 : 0)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if canUndo {
                SecondaryActionButton(
                    title: "Undo", systemImage: "arrow.uturn.backward", role: .accent, isEnabled: runningTask == nil,
                    action: onUndo
                )
                    .waits(
                        for: runningTask,
                        help: outcome.totals.permanent.isEmpty ? "Put everything back" : "Put back what went to the Trash"
                    )
            }
            if outcome.hasItemsInTrash {
                SecondaryActionButton(title: TrashOpener.title, systemImage: "trash", action: onOpenTrash)
            }
        }
        .fixedSize()
    }

    private var successGlow: some View {
        RadialGradient(
            colors: [tint.opacity(0.16), .clear],
            center: .leading,
            startRadius: 10,
            endRadius: 380
        )
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.hero, style: .continuous))
        .allowsHitTesting(false)
    }
}

/// Eight sparkles that fly outward once and fade; decorative only.
private struct SparkleBurst: View {
    let active: Bool
    let radius: CGFloat

    private static let count = 8

    var body: some View {
        ZStack {
            ForEach(0..<Self.count, id: \.self) { index in
                let angle = Double(index) / Double(Self.count) * 2 * .pi
                Image(systemName: index.isMultiple(of: 2) ? "sparkle" : "circle.fill")
                    .font(.system(size: index.isMultiple(of: 2) ? 11 : 5, weight: .bold))
                    .foregroundStyle(index.isMultiple(of: 3) ? AppTheme.warm : AppTheme.accentBright)
                    .offset(
                        x: active ? cos(angle) * radius : 0,
                        y: active ? sin(angle) * radius : 0
                    )
                    .opacity(active ? 0 : 1)
                    .animation(.easeOut(duration: 1.1).delay(0.25), value: active)
            }
        }
    }
}

#if DEBUG
struct CleanResultCard_Previews: PreviewProvider {
    private static let gb: Int64 = 1_000_000_000

    private static func card(_ outcome: CleanupOutcome) -> some View {
        CleanResultCard(
            outcome: outcome, canUndo: outcome.hasItemsInTrash, onUndo: {}, onOpenTrash: {}, onDismiss: {}
        )
    }

    static var previews: some View {
        VStack(spacing: 16) {
            card(CleanupOutcome(totals: .init(permanent: .init(count: 4, bytes: 4 * gb), trash: .zero)))
            card(CleanupOutcome(totals: .init(permanent: .zero, trash: .init(count: 2, bytes: gb))))
            card(CleanupOutcome(
                totals: .init(permanent: .init(count: 4, bytes: 4 * gb), trash: .init(count: 2, bytes: gb)),
                unfinishedCount: 1, skippedCount: 2, skipLines: [
                    SkipReasonLine(text: "2 items skipped: in use.", count: 2, items: [.init(path: "/a", detail: "tail (pid 9)")]),
                ]
            ))
        }
        .padding()
        .frame(width: 820)
    }
}
#endif
