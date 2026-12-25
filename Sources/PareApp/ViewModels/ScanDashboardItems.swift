import Foundation
import PareCore

/// View-facing wrappers around scan results (top-level so views don't reach
/// into `ScanDashboardViewModel` for nested types).

struct SummaryItem: Identifiable, Sendable {
    let id: String
    let category: ScanCategory
    let reclaimableBytes: Int64
    let fileCount: Int
    /// Aggregated folder rows shown in the browser (not raw file count).
    let folderCount: Int
    /// True when a reclaimable member's size is a lower bound, so the total is "at least".
    let hasPartialSize: Bool

    init(summary: ScanCategorySummary, folderCount: Int = 0, hasPartialSize: Bool = false) {
        self.id = summary.category.rawValue
        self.category = summary.category
        self.reclaimableBytes = summary.reclaimableBytes
        self.fileCount = summary.fileCount
        self.folderCount = folderCount
        self.hasPartialSize = hasPartialSize
    }
}

struct FindingItem: Identifiable, Sendable {
    let id: String
    let path: String
    let sizeBytes: Int64
    let category: ScanCategory
    let riskLevel: RiskLevel
    let reason: String
    let confidence: Double
    let lastUsed: Date?

    init(finding: ScanFinding) {
        self.id = "\(finding.path)-\(finding.sizeBytes)"
        self.path = finding.path
        self.sizeBytes = finding.sizeBytes
        self.category = finding.category
        self.riskLevel = finding.riskLevel
        self.reason = finding.reason
        self.confidence = finding.confidence
        self.lastUsed = finding.lastUsed
    }
}

/// Cached totals of what a scan found, so the hero line does not re-scan the findings array.
struct CandidateStats: Equatable, Sendable {
    var safeCount = 0
    var safeBytes: Int64 = 0
    var reviewCount = 0
    var reviewBytes: Int64 = 0

    var cleanableCount: Int { safeCount + reviewCount }

    static func compute(from findings: [ScanFinding]) -> CandidateStats {
        var stats = CandidateStats()
        for finding in findings {
            switch finding.riskLevel {
            case .safe:
                stats.safeCount += 1
                stats.safeBytes += finding.sizeBytes
            case .review:
                stats.reviewCount += 1
                stats.reviewBytes += finding.sizeBytes
            case .advanced:
                continue
            }
        }
        return stats
    }
}
