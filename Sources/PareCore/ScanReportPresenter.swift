import Foundation

/// Presentation helpers shared by the CLI and the app's view models.
///
/// One home for the report-shaping logic that was previously duplicated:
/// largest-items ordering, large-file category groups, byte formatting
/// (consistent units, KB through TB), and risk tags.
public enum ScanReportPresenter {
    /// Large findings for one category, SAFE first then REVIEW, each size-sorted.
    public struct LargeFileGroup: Sendable {
        public let category: ScanCategory
        public let totalBytes: Int64
        public let files: [ScanFinding]
    }

    /// Top-N reclaimable findings by size, then display order SAFE group →
    /// REVIEW group (each still size-sorted) so both risk tiers appear when
    /// they make the cut. ADVANCED findings are never included.
    public static func largestItems(from findings: [ScanFinding], limit: Int) -> [ScanFinding] {
        let reclaimable = findings.filter { $0.riskLevel != .advanced }
        let top = reclaimable.sorted { $0.sizeBytes > $1.sizeBytes }.prefix(limit)
        let safe = top.filter { $0.riskLevel == .safe }
        let review = top.filter { $0.riskLevel == .review }
        return Array(safe + review)
    }

    /// Findings over `ScanPolicy.largeFileThresholdBytes`, grouped by category
    /// (largest category first). Within each group: SAFE first, then REVIEW,
    /// each by size.
    public static func largeFileGroups(from findings: [ScanFinding]) -> [LargeFileGroup] {
        let largeFindings = findings.filter { ScanPolicy.isLargeFile($0.sizeBytes) }
        let grouped = Dictionary(grouping: largeFindings, by: \.category)

        return grouped
            .map { category, files in
                let safe = files.filter { $0.riskLevel == .safe }.sorted { $0.sizeBytes > $1.sizeBytes }
                let review = files.filter { $0.riskLevel == .review }.sorted { $0.sizeBytes > $1.sizeBytes }
                let sortedFiles = safe + review
                let totalBytes = sortedFiles.reduce(0) { $0 + $1.sizeBytes }
                return LargeFileGroup(category: category, totalBytes: totalBytes, files: sortedFiles)
            }
            .sorted { $0.totalBytes > $1.totalBytes }
    }

    /// Formats disk and network byte counts with consistent units (KB/MB/GB/TB, 1 GB = 1000³, as Finder).
    public static func formatBytes(_ bytes: Int64) -> String {
        format(bytes, style: .file)
    }

    /// Formats RAM, swap and process memory (1 GB = 1024³, as Activity Monitor), so a 16 GB Mac reads 16 GB.
    public static func formatMemory(_ bytes: Int64) -> String {
        // The formatter spells zero as "Zero KB".
        bytes == 0 ? "0 KB" : format(bytes, style: .memory)
    }

    private static func format(_ bytes: Int64, style: ByteCountFormatter.CountStyle) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = style
        return formatter.string(fromByteCount: bytes)
    }

    /// One finding's size: "≥ X" when sizing stopped early, "size unknown" when nothing was counted.
    public static func formatFindingSize(bytes: Int64, isComplete: Bool) -> String {
        if isComplete { return formatBytes(bytes) }
        return bytes > 0 ? "≥ " + formatBytes(bytes) : "size unknown"
    }

    /// A reclaimable total, prefixed "at least" when any finding in it is a lower bound.
    public static func formatTotal(bytes: Int64, isPartial: Bool) -> String {
        (isPartial ? "at least " : "") + formatBytes(bytes)
    }

    /// Bracketed risk tag for terminal/report output, e.g. `[SAFE]`.
    public static func riskTag(_ level: RiskLevel) -> String {
        switch level {
        case .safe:     return "[SAFE]"
        case .review:   return "[REVIEW]"
        case .advanced: return "[ADVANCED]"
        }
    }
}
