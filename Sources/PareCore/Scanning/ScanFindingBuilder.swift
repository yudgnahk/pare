import Foundation

/// Builds every whole-folder cache finding, so the exists, age and non-empty gates cannot drift between rules.
public enum ScanFindingBuilder {
    /// A finding for `url`, or `[]` when it is missing, empty or used too recently.
    public static func directoryFindings(
        at url: URL,
        category: ScanCategory,
        riskLevel: RiskLevel,
        reason: String,
        confidence: Double,
        minimumAgeSeconds: TimeInterval = ScanPolicy.reconstructibleCacheMinAgeSeconds,
        sizeIndex: DirectorySizeIndex? = nil
    ) -> [ScanFinding] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        guard ScanPolicy.passesUnusedAge(for: url, minimumAgeSeconds: minimumAgeSeconds) else {
            return []
        }

        let sized = sizeIndex?.directorySizeResult(url: url) ?? FileSystemUtils.directorySize(
            at: url, deadline: Date().addingTimeInterval(DirectorySizeIndex.defaultPerDirectoryBudgetSeconds)
        )
        // An unfinished walk is still reported ("size unknown"), never dropped as empty.
        guard sized.bytes > 0 || !sized.isComplete else { return [] }

        let lastUsed = try? url
            .resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate

        return [ScanFinding(
            category: category,
            riskLevel: riskLevel,
            reason: reason,
            path: url.path,
            sizeBytes: sized.bytes,
            lastUsed: lastUsed,
            confidence: confidence,
            isSizeComplete: sized.isComplete
        )]
    }
}
