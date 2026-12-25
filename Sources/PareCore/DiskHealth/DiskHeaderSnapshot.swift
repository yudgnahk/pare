import Foundation

/// What sits behind the free-space number: purgeable space, swap in use and APFS local snapshots.
public struct DiskHeaderSnapshot: Sendable, Equatable {
    public let purgeableBytes: Int64?
    public let swapUsedBytes: Int64?
    public let localSnapshotCount: Int?

    public init(purgeableBytes: Int64?, swapUsedBytes: Int64?, localSnapshotCount: Int?) {
        self.purgeableBytes = purgeableBytes
        self.swapUsedBytes = swapUsedBytes
        self.localSnapshotCount = localSnapshotCount
    }

    /// Space macOS reports as free "for important usage" beyond what is free right now; never negative.
    public static func purgeableBytes(importantUsage: Int64?, available: Int64?) -> Int64? {
        guard let importantUsage, let available else { return nil }
        return max(importantUsage - available, 0)
    }

    /// "Purgeable 3.2 GB · Swap 6.5 GB · 4 local snapshots", skipping unknown or zero parts.
    public var detailLine: String? {
        var parts: [String] = []
        if let purgeableBytes, purgeableBytes > 0 { parts.append("Purgeable \(ScanReportPresenter.formatBytes(purgeableBytes))") }
        if let swapUsedBytes, swapUsedBytes > 0 { parts.append("Swap \(ScanReportPresenter.formatMemory(swapUsedBytes))") }
        if let localSnapshotCount, localSnapshotCount > 0 {
            parts.append("\(localSnapshotCount) local snapshot\(localSnapshotCount == 1 ? "" : "s")")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Heavy swap on a nearly full disk: the system is short of both memory and room to page.
    public func warnsOfSwapPressure(freeBytes: Int64) -> Bool {
        guard let swapUsedBytes else { return false }
        return HeavySwap.isReached(swapUsedBytes) && LowDisk.isReached(freeBytes: freeBytes)
    }
}

/// Counts snapshot names in `tmutil listlocalsnapshots <volume>` output; nil when the output is not a listing.
public enum LocalSnapshotParser {
    public static func count(fromTmutilOutput output: String) -> Int? {
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        // Headers include "Snapshots for disk /:" and "Snapshots for volume group containing disk /:";
        // names are single tokens, not only `com.apple.*` (backup tools add their own); all carry a date or id,
        // which keeps a one-word error line from counting.
        let isHeader = { (line: String) in line.hasPrefix("Snapshots for ") || line.hasPrefix("No local snapshots") }
        let isSnapshotName = { (line: String) in !line.contains(" ") && line.contains(where: \.isNumber) }
        let snapshots = lines.filter { !isHeader($0) && isSnapshotName($0) }
        let recognized = lines.allSatisfy { isHeader($0) || isSnapshotName($0) }
        return recognized ? snapshots.count : nil
    }
}
