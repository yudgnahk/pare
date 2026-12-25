import Foundation
import PareCore

/// The health card's numbers as text, and the whole card as VoiceOver reads it.
enum HealthFormat {
    static let unread = "—"
    static let spokenUnread = "unavailable"

    static func percent(_ value: Double?) -> String {
        value.map { String(format: "%.0f%%", $0) } ?? unread
    }

    static func bytes(_ value: UInt64?) -> String {
        value.map(ProcessFormat.memory) ?? unread
    }

    static func rate(_ value: Double?) -> String {
        guard let value, value.isFinite else { return unread }
        let bytes = value >= Double(Int64.max) ? Int64.max : Int64(max(0, value))
        // Network rates count in thousands, unlike memory; the formatter spells zero as "Zero KB".
        return (bytes == 0 ? "0 KB" : ScanReportPresenter.formatBytes(bytes)) + "/s"
    }

    /// "GPU 12% · Network ↓ 1.2 MB/s ↑ 80 KB/s".
    static func quietLine(_ vitals: SystemVitalsReading?) -> String {
        "GPU \(percent(vitals?.gpuPercent)) · Network "
            + (networkRates(vitals).map { "↓ \($0.down) ↑ \($0.up)" } ?? unread)
    }

    static func spokenPercent(_ value: Double?) -> String {
        value.map { String(format: "%.0f percent", $0) } ?? spokenUnread
    }

    static func spokenCard(_ health: SystemHealth, meters: [HealthMeterModel], vitals: SystemVitalsReading?) -> String {
        let readings = meters.map { meter in
            "\(meter.title) \(meter.spokenValue)" + (meter.tag.map { ", " + $0.text.lowercased() } ?? "") + "."
        }
        let network = networkRates(vitals).map { "down \($0.down), up \($0.up)" } ?? spokenUnread
        let quiet = "GPU \(spokenPercent(vitals?.gpuPercent)). Network \(network)."
        return (["Mac health: \(health.title). \(health.detail)"] + readings + [quiet]).joined(separator: " ")
    }

    /// Both directions come from one pair of samples, so they are known together or not at all.
    private static func networkRates(_ vitals: SystemVitalsReading?) -> (down: String, up: String)? {
        guard let down = vitals?.networkInBytesPerSecond, let up = vitals?.networkOutBytesPerSecond else { return nil }
        return (rate(down), rate(up))
    }
}
