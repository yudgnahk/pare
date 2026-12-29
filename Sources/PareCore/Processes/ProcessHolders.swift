import Foundation

/// The top-level rows that account for the memory or CPU in use.
public enum ProcessHolders {
    public static let maxMemoryHolders = 2
    /// Tenth of physical memory: below it a branch explains little.
    public static let minMemoryDivisor: UInt64 = 10
    /// Half of one core.
    public static let minCPUPercent = 50.0

    /// Heaviest first; empty when the machine's memory size is unknown.
    public static func memory(in tree: ProcessTree, totalBytes: UInt64?) -> [ProcessNode] {
        guard let totalBytes, totalBytes > 0 else { return [] }
        let heavy = tree.roots
            .filter { $0.branchFootprintBytes >= totalBytes / minMemoryDivisor }
            .sorted { ($1.branchFootprintBytes, $0.id) < ($0.branchFootprintBytes, $1.id) }
        return Array(heavy.prefix(maxMemoryHolders))
    }

    public static func cpu(in tree: ProcessTree) -> ProcessNode? {
        tree.roots
            .filter { ($0.branchCPUPercent ?? 0) >= minCPUPercent }
            .max { ($0.branchCPUPercent ?? 0, $1.id) < ($1.branchCPUPercent ?? 0, $0.id) }
    }
}
