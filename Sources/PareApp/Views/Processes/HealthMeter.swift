import PareCore
import SwiftUI

/// Memory, CPU or swap as text and points, from the last reading and the ones before it.
struct HealthMeterModel: Equatable {
    struct Limit: Equatable {
        let value: Double
        let label: String

        /// The label covers the older readings, so it goes under the line when most of those are over it.
        func labelGoesBelow(_ points: [Double?], capacity: Int = VitalsHistory.capacity) -> Bool {
            let covered = points.suffix(capacity).dropLast(capacity * 2 / 5).compactMap { $0 }
            return 2 * covered.filter { $0 >= value }.count > covered.count
        }
    }

    let title: String
    let value: String
    /// The number for VoiceOver, without the title.
    let spokenValue: String
    var detail: String? = nil
    var tag: SystemHealth.Tag? = nil
    let points: [Double?]
    /// The value at the top of the sparkline; 0 draws none.
    let upperBound: Double
    var limit: Limit? = nil
    var help: String? = nil

    static func all(vitals: SystemVitalsReading?, history: VitalsHistory) -> [HealthMeterModel] {
        [memory(vitals, history), cpu(vitals, history), swap(vitals, history)]
    }

    private static func memory(_ vitals: SystemVitalsReading?, _ history: VitalsHistory) -> HealthMeterModel {
        let total = vitals?.memoryTotalBytes.map { "of " + ProcessFormat.memory($0) }
        return HealthMeterModel(
            title: "Memory",
            value: HealthFormat.bytes(vitals?.memoryUsedBytes),
            spokenValue: vitals?.memoryUsedBytes.map { used in
                [ProcessFormat.memory(used), total].compactMap { $0 }.joined(separator: " ")
            } ?? HealthFormat.spokenUnread,
            detail: total,
            tag: SystemHealth.memoryTag(vitals?.memoryPressure),
            points: points(history, \.memoryUsedBytes),
            upperBound: Double(vitals?.memoryTotalBytes ?? 0),
            help: "App, wired and compressed memory, as Activity Monitor counts it."
        )
    }

    private static func cpu(_ vitals: SystemVitalsReading?, _ history: VitalsHistory) -> HealthMeterModel {
        HealthMeterModel(
            title: "CPU",
            value: HealthFormat.percent(vitals?.cpuPercent),
            spokenValue: HealthFormat.spokenPercent(vitals?.cpuPercent),
            detail: "all cores",
            points: history.points.map(\.cpuPercent),
            upperBound: 100,
            help: "Share of all cores. Rows count one core as 100%."
        )
    }

    private static func swap(_ vitals: SystemVitalsReading?, _ history: VitalsHistory) -> HealthMeterModel {
        let points = points(history, \.swapUsedBytes)
        let limit = Double(HeavySwap.limitBytes)
        return HealthMeterModel(
            title: "Swap",
            value: HealthFormat.bytes(vitals?.swapUsedBytes),
            spokenValue: vitals?.swapUsedBytes.map(ProcessFormat.memory) ?? HealthFormat.spokenUnread,
            tag: SystemHealth.swapTag(vitals?.swapUsedBytes),
            points: points,
            upperBound: max(2 * limit, points.compactMap { $0 }.max() ?? 0),
            limit: Limit(value: limit, label: "heavy from " + ScanReportPresenter.formatMemory(HeavySwap.limitBytes))
        )
    }

    private static func points(_ history: VitalsHistory, _ bytes: KeyPath<VitalsHistory.Point, UInt64?>) -> [Double?] {
        // Not `map(Double.init)`: for a `UInt64` that picks `init(bitPattern:)`.
        history.points.map { point in point[keyPath: bytes].map { Double($0) } }
    }
}

/// Eyebrow and tag, the number, and its sparkline.
struct HealthMeter: View {
    /// Not minutes: samples come less often behind another app.
    static let trendHelp = "The last few minutes, while this tab was open."

    let model: HealthMeterModel

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            VStack(alignment: .leading, spacing: 2) {
                heading
                number
            }
            .help(model.help ?? "")
            trend
                .frame(height: scale.scaled(36))
                .help(Self.trendHelp)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // One `Text` per line, so at a large zoom all of it shrinks instead of the number being cut.

    private var heading: some View {
        let title = Text(model.title.uppercased())
            .font(scale.eyebrow)
            .tracking(1.1)
            .foregroundColor(AppTheme.textTertiary)
        // Not a `Badge`: its fill on the tinted card takes the text under 4.5:1 in light.
        let tag = model.tag.map { tag in
            Text("  " + tag.text)
                .font(scale.font(11, weight: .bold))
                .foregroundColor(HealthStyle.tagSwatch(tag).color)
        }
        return (tag.map { title + $0 } ?? title)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private var number: some View {
        let value = Text(model.value)
            .font(scale.font(19, weight: .semibold, design: .rounded))
            .foregroundColor(AppTheme.textPrimary)
        let detail = model.detail.map { detail in
            Text("  " + detail)
                .font(scale.rowMeta)
                .foregroundColor(AppTheme.textTertiary)
        }
        return (detail.map { value + $0 } ?? value)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private var trend: some View {
        ZStack {
            if let limit = model.limit {
                SparklineLimitLine(value: limit.value, upperBound: model.upperBound)
                    .stroke(AppTheme.textTertiary, style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                limitLabel(limit)
            }
            Sparkline(points: model.points, upperBound: model.upperBound, color: HealthStyle.trendSwatch(model.tag).color)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(AppTheme.Hairline.standard).frame(height: 1)
        }
    }

    private func limitLabel(_ limit: HealthMeterModel.Limit) -> some View {
        GeometryReader { geometry in
            let frame = CGRect(origin: .zero, size: geometry.size).insetBy(dx: 0, dy: SparklineShape.inset)
            let y = SparklineGeometry.level(limit.value, upperBound: model.upperBound, in: frame)
            let goesBelow = limit.labelGoesBelow(model.points) && geometry.size.height - y >= scale.scaled(13)
            Text(limit.label)
                .font(scale.font(10, weight: .medium))
                .foregroundStyle(AppTheme.textTertiary)
                .lineLimit(1)
                .frame(height: goesBelow ? geometry.size.height - y : y, alignment: goesBelow ? .top : .bottom)
                .offset(y: goesBelow ? y : 0)
        }
    }
}
