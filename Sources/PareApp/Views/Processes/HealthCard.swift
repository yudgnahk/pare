import PareCore
import SwiftUI

/// The verdict, three meters, apps that may be quit while memory is short, and GPU and network in one quiet line.
struct HealthCard: View {
    let health: SystemHealth
    let vitals: SystemVitalsReading?
    let history: VitalsHistory
    var suggestions: [QuitSuggestion] = []
    var isQuitting = false
    var onSelect: (ProcessID) -> Void = { _ in }
    /// The pointer is over the suggestions, so they hold still.
    var onAim: (Bool) -> Void = { _ in }

    /// Page content width, before scale, under which the meters move below the verdict.
    private static let wideContentWidth: CGFloat = 820

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        let meters = HealthMeterModel.all(vitals: vitals, history: history)
        GlassCard(padding: 0, cornerRadius: AppTheme.Radius.hero) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                summary(meters)
                if !suggestions.isEmpty { suggestionStrip }
                quietLine
                    // Spoken as part of the summary.
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, AppTheme.Spacing.xl)
            .padding(.vertical, AppTheme.Spacing.lg)
            .background { wash }
        }
    }

    private func summary(_ meters: [HealthMeterModel]) -> some View {
        ViewThatFits(in: .horizontal) {
            wide(meters)
            narrow(meters)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HealthFormat.spokenCard(health, meters: meters, vitals: vitals))
    }

    private var suggestionStrip: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
            Rectangle().fill(AppTheme.Hairline.standard).frame(height: 1)
            QuitSuggestionStrip(suggestions: suggestions, isQuitting: isQuitting, onSelect: onSelect)
        }
        .onHover(perform: onAim)
        // No hover ends on a view that is gone, which would hold the rows for good.
        .onDisappear { onAim(false) }
        .transaction { $0.animation = nil }
    }

    private func wide(_ meters: [HealthMeterModel]) -> some View {
        let width = scale.scaled(Self.wideContentWidth) - 2 * AppTheme.Spacing.xl
        return HStack(spacing: 0) {
            verdict
                .padding(.trailing, AppTheme.Spacing.lg)
            row(meters, dividesFirst: true)
                .frame(width: 3 * scale.space(178))
        }
        // The ideal width is what `ViewThatFits` compares, so long text never decides the layout.
        .frame(minWidth: width, idealWidth: width, maxWidth: .infinity)
    }

    private func narrow(_ meters: [HealthMeterModel]) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            verdict
            Rectangle().fill(AppTheme.Hairline.standard).frame(height: 1)
            row(meters, dividesFirst: false)
        }
    }

    private var verdict: some View {
        HStack(spacing: AppTheme.Spacing.md) {
            Image(systemName: HealthStyle.symbol(health.severity))
                .font(scale.font(28, weight: .semibold))
                .foregroundStyle(HealthStyle.swatch(health.severity).color)
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                Text(health.title)
                    .font(scale.font(20, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(2)
                Text(health.detail)
                    .font(scale.body)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(3)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(health.detailHelp ?? health.detail)
        .motionAwareAnimation(AppTheme.Motion.standard, value: health.severity)
    }

    private func row(_ meters: [HealthMeterModel], dividesFirst: Bool) -> some View {
        HStack(alignment: .top, spacing: AppTheme.Spacing.md) {
            ForEach(Array(meters.enumerated()), id: \.element.title) { index, meter in
                HStack(alignment: .top, spacing: AppTheme.Spacing.md) {
                    if index > 0 || dividesFirst {
                        Rectangle().fill(AppTheme.Hairline.standard).frame(width: 1)
                    }
                    HealthMeter(model: meter)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        // A sample can arrive inside someone else's animation; numbers and lines still snap.
        .transaction { $0.animation = nil }
    }

    private var quietLine: some View {
        Text(HealthFormat.quietLine(vitals))
            .font(scale.rowMeta)
            .monospacedDigit()
            .foregroundStyle(AppTheme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
            .help("Main network interface only; VPN tunnels are not added on top.")
            .transaction { $0.animation = nil }
    }

    private var wash: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.hero, style: .continuous)
        let isTinted = HealthStyle.wash(health.severity) != nil
        return shape
            .fill(HealthStyle.wash(health.severity)?.color ?? .clear)
            .overlay(shape.strokeBorder(HealthStyle.swatch(health.severity).color.opacity(isTinted ? 0.38 : 0), lineWidth: 1))
            .motionAwareAnimation(AppTheme.Motion.standard, value: health.severity)
    }
}

extension HealthCard: Equatable {
    /// Skips the card when only a row was opened or ticked.
    nonisolated static func == (lhs: HealthCard, rhs: HealthCard) -> Bool {
        lhs.health == rhs.health && lhs.vitals == rhs.vitals && lhs.history == rhs.history
            && lhs.suggestions == rhs.suggestions && lhs.isQuitting == rhs.isQuitting
    }
}

/// Symbols and colours of the card; swatches, so the contrast tests read what is drawn.
enum HealthStyle {
    static func symbol(_ severity: SystemHealth.Severity) -> String {
        switch severity {
        case .normal: return "checkmark.circle.fill"
        case .unknown: return "questionmark.circle.fill"
        case .notice, .warning, .critical: return "exclamationmark.triangle.fill"
        }
    }

    static func swatch(_ severity: SystemHealth.Severity) -> ThemeSwatch {
        switch severity {
        case .normal: return AppTheme.Swatch.success
        case .unknown, .notice: return AppTheme.Swatch.textSecondary
        case .warning: return AppTheme.Swatch.warning
        case .critical: return AppTheme.Swatch.review
        }
    }

    /// Only a warning or critical verdict tints the card.
    static func wash(_ severity: SystemHealth.Severity) -> ThemeSwatch? {
        guard severity >= .warning else { return nil }
        let tint = swatch(severity)
        return ThemeSwatch(light: RGBA(tint.light.hex, alpha: 0.07), dark: RGBA(tint.dark.hex, alpha: 0.10))
    }

    static func tagSwatch(_ tag: SystemHealth.Tag) -> ThemeSwatch {
        tag.severity == .critical ? AppTheme.Swatch.review : AppTheme.Swatch.warning
    }

    /// The line takes its tag's colour.
    static func trendSwatch(_ tag: SystemHealth.Tag?) -> ThemeSwatch {
        tag.map(tagSwatch) ?? AppTheme.Swatch.accent
    }
}

#if DEBUG
struct HealthCard_Previews: PreviewProvider {
    static var previews: some View {
        let history = SnapshotFixtures.history(of: SnapshotFixtures.calmReadings)
        let health = SystemHealth.make(
            vitals: SnapshotFixtures.vitals, volume: nil, tree: SnapshotFixtures.processTree, history: history
        )
        HealthCard(health: health, vitals: SnapshotFixtures.vitals, history: history)
            .frame(width: 952)
            .padding(24)
            .background(AppTheme.base)
            .previewDisplayName("HealthCard")
    }
}
#endif
