import Foundation
import PareCore

/// One line instead of a health score: the most urgent thing about the machine, or that all is well.
struct SystemStatusLine: Equatable {
    enum Severity: Int, Comparable {
        case normal, notice, warning, critical
        static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    static let heavySwapBytes: UInt64 = 4 << 30
    /// Same threshold as the sidebar meter's "running low", so the two never disagree.
    static let lowDiskFraction = StorageMeter.lowSpaceThreshold
    static let lowDiskBytes: Int64 = 5 << 30
    static let busyCPUPercent = 90.0

    let text: String
    let severity: Severity

    static func make(_ vitals: SystemVitalsReading?, volume: VolumeUsage?) -> SystemStatusLine {
        var candidates: [SystemStatusLine] = []
        if let vitals {
            switch vitals.memoryPressure {
            case .critical: candidates.append(.init(text: "Memory is critically low.", severity: .critical))
            case .warning: candidates.append(.init(text: "Memory is under pressure.", severity: .warning))
            default: break
            }
            if vitals.thermal >= .serious {
                candidates.append(.init(text: "Your Mac is running hot.", severity: vitals.thermal == .critical ? .critical : .warning))
            }
            if let swap = vitals.swapUsedBytes, swap >= heavySwapBytes {
                candidates.append(.init(text: "Heavy swap: \(ProcessFormat.memory(swap)).", severity: .notice))
            }
            if let cpu = vitals.cpuPercent, cpu >= busyCPUPercent {
                candidates.append(.init(text: "CPU is busy.", severity: .notice))
            }
        }
        if let volume, volume.totalBytes > 0,
           volume.availableBytes < lowDiskBytes || Double(volume.availableBytes) / Double(volume.totalBytes) < lowDiskFraction {
            candidates.append(.init(text: "Disk space is low.", severity: .warning))
        }
        // Stable sort keeps the listed order within a severity.
        return candidates.enumerated().max { ($0.element.severity, -$0.offset) < ($1.element.severity, -$1.offset) }?.element
            ?? .init(text: "All normal.", severity: .normal)
    }
}
