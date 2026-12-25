import Foundation

/// Swap in use. Explain-only: macOS frees swap itself once memory
/// pressure drops, and the swap files must never be deleted.
public struct SwapUsageRule: ScanRule {
    public let id = "swap-usage"
    public let title = "Swap In Use"
    public let reason = "Memory swapped to disk"
    public let category: ScanCategory = .diagnostics
    public let riskLevel: RiskLevel = .advanced
    public let confidence: Double = 0.9

    /// Where macOS keeps swap files; root-owned, and diagnostics are blocked from cleanup anyway.
    public static let findingPath = "/private/var/vm"

    private let usedBytes: @Sendable () -> Int64?

    /// `usedBytes` answers nil when swap could not be read; then nothing is reported.
    public init(usedBytes: @escaping @Sendable () -> Int64? = { SwapUsage.currentUsedBytes() }) {
        self.usedBytes = usedBytes
    }

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        guard let used = usedBytes(), HeavySwap.isReached(used) else { return [] }
        let size = ScanReportPresenter.formatMemory(used)
        return [ScanFinding(
            category: category,
            riskLevel: riskLevel,
            reason: "\(size) of swap in use — close memory-heavy apps or restart to release it",
            path: Self.findingPath,
            sizeBytes: used,
            lastUsed: nil,
            confidence: confidence,
            annotations: [
                .explainOnly(action: "Quit memory-heavy apps or restart"), .noteAction(.showProcesses(pids: [])),
                .brief(DiagnosticBrief(kind: .swapUsage, title: "Swap is taking disk space", fact: size)),
            ]
        )]
    }
}
