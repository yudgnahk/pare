import Foundation

public enum ScanCategory: String, CaseIterable, Sendable {
    case userCaches = "User Caches"
    case temporaryFiles = "Temporary Files"
    case logsAndCrashReports = "Logs and Crash Reports"
    case browserCaches = "Browser Caches"
    case developerBuildArtifacts = "Developer Build Artifacts"
    case developerPackageCaches = "Developer Package Caches"
    case developerSimulatorCaches = "Developer Simulator Caches"
    case designerCaches = "Designer Caches"
    case videoBuilderCaches = "Video Builder Caches"
    case aiToolCaches = "AI Tool Caches"
    case installerFiles = "Installer Files"
    case applications = "Applications"
    case projectArtifacts = "Project Artifacts"
    case deviceBackups = "Device Backups"
    case productivityCaches = "Productivity Caches"
    case launchAgents = "Launch Agents"
    /// Explain-only findings (swap, deleted-but-open files): reported, never reclaimable or cleanable.
    case diagnostics = "Diagnostics"
}

public enum RiskLevel: String, Sendable {
    case safe
    case review
    case advanced

    /// Ordering used when overlapping findings must agree on one risk level.
    var severity: Int {
        switch self {
        case .safe: return 0
        case .review: return 1
        case .advanced: return 2
        }
    }
}

public struct ScannedFile: Sendable {
    public let url: URL
    public let sizeBytes: Int64
    public let lastModified: Date?

    public init(url: URL, sizeBytes: Int64, lastModified: Date?) {
        self.url = url
        self.sizeBytes = sizeBytes
        self.lastModified = lastModified
    }
}

public struct ScanFinding: Sendable {
    public let category: ScanCategory
    public let riskLevel: RiskLevel
    /// Human-readable reason this file was flagged (copied from the matching `ScanRule`).
    public let reason: String
    public let path: String
    public let sizeBytes: Int64
    public let lastUsed: Date?
    public let confidence: Double
    public let annotations: [FindingAnnotation]
    /// False when sizing stopped at its deadline: `sizeBytes` is then a lower bound, never a guess.
    public let isSizeComplete: Bool

    public init(
        category: ScanCategory,
        riskLevel: RiskLevel,
        reason: String,
        path: String,
        sizeBytes: Int64,
        lastUsed: Date?,
        confidence: Double,
        annotations: [FindingAnnotation] = [],
        isSizeComplete: Bool = true
    ) {
        self.category = category
        self.riskLevel = riskLevel
        self.reason = reason
        self.path = path
        self.sizeBytes = sizeBytes
        self.lastUsed = lastUsed
        self.confidence = confidence
        self.annotations = annotations
        self.isSizeComplete = isSizeComplete
    }
}

extension ScanFinding {
    /// A copy with the given fields replaced; every other field, `isSizeComplete` included, carries over.
    public func copy(
        riskLevel: RiskLevel? = nil,
        reason: String? = nil,
        annotations: [FindingAnnotation]? = nil
    ) -> ScanFinding {
        ScanFinding(
            category: category,
            riskLevel: riskLevel ?? self.riskLevel,
            reason: reason ?? self.reason,
            path: path,
            sizeBytes: sizeBytes,
            lastUsed: lastUsed,
            confidence: confidence,
            annotations: annotations ?? self.annotations,
            isSizeComplete: isSizeComplete
        )
    }
}

extension ScanFinding {
    /// An Xcode archive or a device's last (encrypted) backup: nothing can bring it back, so no bulk clean may take it.
    public var mayBeOnlyCopy: Bool {
        annotations.contains(.onlyDeviceBackup) || annotations.contains(.onlyEncryptedDeviceBackup)
            // The cheap check first: this runs for every finding of a scan.
            || (path.contains("/Xcode/") && ScanPolicy.isInXcodeArchives(URL(fileURLWithPath: path)))
    }
}

public struct ScanCategorySummary: Sendable {
    public let category: ScanCategory
    public let reclaimableBytes: Int64
    public let fileCount: Int

    public init(category: ScanCategory, reclaimableBytes: Int64, fileCount: Int) {
        self.category = category
        self.reclaimableBytes = reclaimableBytes
        self.fileCount = fileCount
    }
}

/// A rule whose scan threw — "rule failed" is not "rule found nothing" (R1.2).
public struct ScanRuleFailure: Sendable {
    public let ruleID: String
    public let ruleTitle: String
    public let message: String

    public init(ruleID: String, ruleTitle: String, message: String) {
        self.ruleID = ruleID
        self.ruleTitle = ruleTitle
        self.message = message
    }
}

/// A rule that stopped early: its findings are partial, not a full picture.
public struct ScanIncompleteRule: Sendable {
    public let ruleID: String
    public let ruleTitle: String
    public let message: String

    public init(ruleID: String, ruleTitle: String, message: String) {
        self.ruleID = ruleID
        self.ruleTitle = ruleTitle
        self.message = message
    }
}

public struct ScanReport: Sendable {
    public let findings: [ScanFinding]
    public let summaries: [ScanCategorySummary]
    /// Rules that failed during this scan (R1.2). Empty on a fully clean run.
    public let ruleFailures: [ScanRuleFailure]
    /// Distinct locations the traversal could not read — permission gaps,
    /// typically missing Full Disk Access (R1.3). Sorted for stable display.
    public let unreadableLocations: [String]
    /// Rules that returned partial findings because they stopped early.
    public let incompleteRules: [ScanIncompleteRule]

    public init(
        findings: [ScanFinding],
        summaries: [ScanCategorySummary],
        ruleFailures: [ScanRuleFailure] = [],
        unreadableLocations: [String] = [],
        incompleteRules: [ScanIncompleteRule] = []
    ) {
        self.findings = findings
        self.summaries = summaries
        self.ruleFailures = ruleFailures
        self.unreadableLocations = unreadableLocations
        self.incompleteRules = incompleteRules
    }

    /// True when a reclaimable finding's size is a lower bound, so the total is "at least".
    public var hasPartialSizes: Bool {
        Self.hasPartialSizes(in: findings)
    }

    public static func hasPartialSizes(in findings: [ScanFinding]) -> Bool {
        findings.contains { !$0.isSizeComplete && $0.riskLevel != .advanced }
    }

    /// Categories whose reclaimable total is a lower bound; `.advanced` is ignored as in `hasPartialSizes(in:)`.
    public static func categoriesWithPartialSizes(in findings: [ScanFinding]) -> Set<ScanCategory> {
        Set(findings.lazy.filter { !$0.isSizeComplete && $0.riskLevel != .advanced }.map(\.category))
    }

    /// Sum of category reclaimable totals. Excludes `.advanced` findings (detect-only);
    /// those remain in `findings` but are not counted as reclaimable by `ScanRunner`.
    public var totalReclaimableBytes: Int64 {
        summaries.reduce(0) { $0 + $1.reclaimableBytes }
    }
}
