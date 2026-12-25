import Foundation
import PareCore

/// A verdict instead of a health score: the most urgent thing about the machine and who is behind it.
struct SystemHealth: Equatable {
    enum Severity: Int, Comparable {
        case unknown, normal, notice, warning, critical
        static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// A short label beside a meter.
    struct Tag: Equatable {
        let text: String
        let severity: Severity
    }

    static let busyCPUPercent = 90.0
    /// In a row, so one spike does not change the verdict.
    static let busyCPUSamples = 3
    static let oneCoreHelp = "100% is one core."

    let title: String
    let detail: String
    var detailHelp: String? = nil
    let severity: Severity
    /// Memory pressure or heavy swap: quitting something is what helps.
    var isAboutMemory = false

    static func make(vitals: SystemVitalsReading?, volume: VolumeUsage?, tree: ProcessTree, history: VitalsHistory) -> SystemHealth {
        let candidates = [
            pressureVerdict(vitals, tree: tree),
            heatVerdict(vitals, tree: tree),
            swapVerdict(vitals, volume: volume, tree: tree),
            busyVerdict(history, tree: tree)
        ].compactMap { $0 }
        // The earlier line wins within a severity.
        let worst = candidates.enumerated().max { ($0.element.severity, -$0.offset) < ($1.element.severity, -$1.offset) }
        return worst?.element ?? calmVerdict(vitals, tree: tree)
    }

    static func memoryTag(_ pressure: MemoryPressure?) -> Tag? {
        switch pressure {
        case .warning: return Tag(text: "Pressure", severity: .warning)
        case .critical: return Tag(text: "Critical", severity: .critical)
        default: return nil
        }
    }

    static func swapTag(_ usedBytes: UInt64?) -> Tag? {
        isHeavy(usedBytes) ? Tag(text: "Heavy", severity: .notice) : nil
    }

    private static func isHeavy(_ swapBytes: UInt64?) -> Bool {
        swapBytes.map { HeavySwap.isReached(Int64(clamping: $0)) } ?? false
    }

    private static func pressureVerdict(_ vitals: SystemVitalsReading?, tree: ProcessTree) -> SystemHealth? {
        guard let tag = memoryTag(vitals?.memoryPressure) else { return nil }
        return SystemHealth(
            title: tag.severity == .critical ? "Memory is critically low" : "Memory is under pressure",
            detail: memoryHoldersLine(tree, vitals: vitals),
            severity: tag.severity,
            isAboutMemory: true
        )
    }

    private static func heatVerdict(_ vitals: SystemVitalsReading?, tree: ProcessTree) -> SystemHealth? {
        guard let thermal = vitals?.thermal, thermal >= .serious else { return nil }
        return cpuVerdict(title: "Your Mac is running hot", tree: tree, severity: thermal == .critical ? .critical : .warning)
    }

    private static func swapVerdict(_ vitals: SystemVitalsReading?, volume: VolumeUsage?, tree: ProcessTree) -> SystemHealth? {
        guard let used = vitals?.swapUsedBytes, isHeavy(used) else { return nil }
        var detail = memoryHoldersLine(tree, vitals: vitals)
        if let free = volume?.availableBytes, LowDisk.isReached(freeBytes: free) {
            detail = detail.dropLast() + ", and the disk is nearly full."
        }
        return SystemHealth(title: "Heavy swap: \(ProcessFormat.memory(used))", detail: detail, severity: .notice, isAboutMemory: true)
    }

    private static func busyVerdict(_ history: VitalsHistory, tree: ProcessTree) -> SystemHealth? {
        let recent = history.points.suffix(busyCPUSamples)
        guard recent.count == busyCPUSamples,
              recent.allSatisfy({ ($0.cpuPercent ?? 0) >= busyCPUPercent }) else { return nil }
        return cpuVerdict(title: "CPU is busy", tree: tree, severity: .notice)
    }

    /// "All normal" only when memory pressure, swap and heat (part of every reading) were read.
    private static func calmVerdict(_ vitals: SystemVitalsReading?, tree: ProcessTree) -> SystemHealth {
        let missing: String? = vitals?.memoryPressure == nil ? "Memory pressure unavailable."
            : vitals?.swapUsedBytes == nil ? "Swap unavailable." : nil
        guard let missing else {
            // Without a process list nothing is known about what runs.
            let detail = tree.roots.isEmpty ? "Memory, swap and heat are fine." : "Nothing needs quitting."
            return SystemHealth(title: "All normal", detail: detail, severity: .normal)
        }
        return SystemHealth(title: "Health partly unknown", detail: missing, severity: .unknown)
    }

    private static let noHolderLine = "No single app stands out."

    private static func memoryHoldersLine(_ tree: ProcessTree, vitals: SystemVitalsReading?) -> String {
        let holders = ProcessHolders.memory(in: tree, totalBytes: vitals?.memoryTotalBytes)
        guard !holders.isEmpty else { return noHolderLine }
        let size = ProcessFormat.memory(holders.reduce(0) { $0 + $1.branchFootprintBytes })
        if holders.count == 1 { return "\(holders[0].name) holds \(size)." }
        // At most two holders, see `ProcessHolders.maxMemoryHolders`.
        if holders[0].name == holders[1].name { return "Two \(holders[0].name) processes hold \(size)." }
        return "\(holders[0].name) and \(holders[1].name) hold \(size)."
    }

    private static func cpuVerdict(title: String, tree: ProcessTree, severity: Severity) -> SystemHealth {
        guard let holder = ProcessHolders.cpu(in: tree), let percent = holder.branchCPUPercent else {
            return SystemHealth(title: title, detail: noHolderLine, severity: severity)
        }
        let detail = "\(holder.name) uses \(String(format: "%.0f", percent))% CPU."
        return SystemHealth(title: title, detail: detail, detailHelp: oneCoreHelp, severity: severity)
    }
}
