import SwiftUI
import PareCore

/// One read-only machine metric: label, big value, optional short detail and badge.
struct VitalCard: View {
    let title: String
    let value: String
    var detail: String? = nil
    var badge: (text: String, color: Color)? = nil
    var help: String? = nil

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title)
                    .font(scale.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let badge {
                    Badge(text: badge.text, color: badge.color)
                }
            }
            Text(value)
                .font(scale.font(17, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(detail ?? " ")
                .font(scale.rowMeta)
                .monospacedDigit()
                .foregroundStyle(AppTheme.textTertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, AppTheme.Spacing.md)
        .padding(.vertical, AppTheme.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.row, style: .continuous))
        .help(help ?? "")
        .accessibilityElement(children: .combine)
    }
}

/// CPU · GPU · Memory · Swap · Free space · Network · Thermals, plus the health verdict.
struct SystemVitalsPanel: View {
    let health: SystemHealth
    let vitals: SystemVitalsReading?
    let volume: VolumeUsage?

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
            verdict
            // One row, else 4 + 3, else adaptive. A non-lazy Grid reports its widest card's ideal width,
            // so ViewThatFits skips it when a detail line would truncate.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppTheme.Spacing.sm) {
                    Group { cards }.frame(minWidth: scale.scaled(128), maxWidth: .infinity)
                }
                Grid(horizontalSpacing: AppTheme.Spacing.sm, verticalSpacing: AppTheme.Spacing.sm) {
                    GridRow { Group { firstRow }.frame(minWidth: scale.scaled(128), maxWidth: .infinity) }
                    GridRow { Group { secondRow }.frame(minWidth: scale.scaled(128), maxWidth: .infinity) }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: scale.scaled(128)), spacing: AppTheme.Spacing.sm)],
                          spacing: AppTheme.Spacing.sm) {
                    cards
                }
            }
        }
    }

    private var verdict: some View {
        HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.sm) {
            Label(health.title, systemImage: Self.symbol(health.severity))
                .font(scale.font(13, weight: .semibold))
                .foregroundStyle(Self.color(health.severity))
            Text(health.detail)
                .font(scale.rowMeta)
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
                .help(health.detailHelp ?? health.detail)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var cards: some View {
        firstRow
        secondRow
    }

    @ViewBuilder
    private var firstRow: some View {
        VitalCard(title: "CPU", value: Self.percent(vitals?.cpuPercent), detail: "all cores",
                  help: "Share of all cores. Rows count one core as 100%.")
        VitalCard(title: "GPU", value: Self.percent(vitals?.gpuPercent))
        VitalCard(title: "Memory", value: Self.bytes(vitals?.memoryUsedBytes),
                  detail: vitals?.memoryTotalBytes.map { "of " + ProcessFormat.memory($0) },
                  badge: SystemHealth.memoryTag(vitals?.memoryPressure).map { ($0.text, Self.color($0.severity)) },
                  help: "App, wired and compressed memory, as Activity Monitor counts it.")
        VitalCard(title: "Swap", value: Self.bytes(vitals?.swapUsedBytes),
                  detail: vitals?.swapTotalBytes.map { "of " + ProcessFormat.memory($0) })
    }

    @ViewBuilder
    private var secondRow: some View {
        VitalCard(title: "Free space", value: volume?.availableText ?? "—",
                  detail: volume.map { "of " + ScanReportPresenter.formatBytes($0.totalBytes) })
        VitalCard(title: "Network", value: Self.rate(vitals?.networkInBytesPerSecond, arrow: "↓"),
                  detail: vitals?.networkOutBytesPerSecond.map { Self.rate($0, arrow: "↑") + (vitals?.networkInterface.map { " · " + $0 } ?? "") },
                  help: "Main network interface only; VPN tunnels are not added on top.")
        VitalCard(title: "Thermals", value: Self.temperature(vitals), detail: Self.fan(vitals),
                  badge: Self.thermalBadge(vitals?.thermal),
                  help: "Hottest CPU sensor and fan speed, read only.")
    }

    static func symbol(_ severity: SystemHealth.Severity) -> String {
        switch severity {
        case .normal: return "checkmark.circle.fill"
        case .unknown: return "questionmark.circle.fill"
        case .notice, .warning, .critical: return "exclamationmark.triangle.fill"
        }
    }

    static func color(_ severity: SystemHealth.Severity) -> Color {
        switch severity {
        case .normal: return AppTheme.success
        case .unknown, .notice: return AppTheme.textSecondary
        case .warning: return AppTheme.warning
        case .critical: return AppTheme.review
        }
    }

    static func percent(_ value: Double?) -> String {
        value.map { String(format: "%.0f%%", $0) } ?? "—"
    }

    static func bytes(_ value: UInt64?) -> String {
        value.map(ProcessFormat.memory) ?? "—"
    }

    static func rate(_ value: Double?, arrow: String) -> String {
        guard let value, value.isFinite else { return "—" }
        let bytes = value >= Double(Int64.max) ? Int64.max : Int64(max(0, value))
        // Network rates count in thousands, unlike memory; the formatter spells zero as "Zero KB".
        return arrow + " " + (bytes == 0 ? "0 KB" : ScanReportPresenter.formatBytes(bytes)) + "/s"
    }

    static func temperature(_ vitals: SystemVitalsReading?) -> String {
        guard let vitals else { return "—" }
        if let celsius = vitals.cpuTemperatureCelsius { return String(format: "%.0f °C", celsius) }
        switch vitals.thermal {
        case .nominal: return "Normal"
        case .fair: return "Warm"
        case .serious: return "Hot"
        case .critical: return "Very hot"
        }
    }

    /// Hidden on fanless Macs; a fan stopped at idle reads "Fan off".
    static func fan(_ vitals: SystemVitalsReading?) -> String? {
        guard let vitals, let count = vitals.fanCount, count > 0 else { return nil }
        guard let rpm = vitals.fanRPM, rpm >= 1 else { return "Fan off" }
        return "Fan \(Int(rpm.rounded()).formatted()) rpm"
    }

    static func thermalBadge(_ thermal: ThermalLevel?) -> (text: String, color: Color)? {
        switch thermal {
        case .serious: return ("Hot", AppTheme.warning)
        case .critical: return ("Very hot", AppTheme.review)
        default: return nil
        }
    }
}

#if DEBUG
struct SystemVitalsPanel_Previews: PreviewProvider {
    static var previews: some View {
        let volume = VolumeUsage(name: "Macintosh HD", totalBytes: 228 << 30, availableBytes: 35 << 30)
        let health = SystemHealth.make(vitals: SnapshotFixtures.vitals, volume: volume, tree: SnapshotFixtures.processTree, history: VitalsHistory())
        SystemVitalsPanel(health: health, vitals: SnapshotFixtures.vitals, volume: volume)
            .frame(width: 760)
            .padding(24)
            .background(AppTheme.base)
            .previewDisplayName("SystemVitalsPanel")
    }
}
#endif
