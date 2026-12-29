import Foundation

/// How recently files under a cache were written; reads leave no trace, so this says nothing about use.
public enum CacheActivity: String, Sendable, Equatable {
    case hot, warm, cold
}

public enum CacheActivityClassifier {
    /// Hot/cold cut-offs settled at 3 and 30 days (maintainer, 2026-10-13).
    public static let defaultHotDays = 3
    public static let defaultColdDays = 30

    /// Newest entry within `hotDays` (or in the future) is hot, none newer than `coldDays` is cold, unknown is warm.
    public static func classify(
        newestEntryDate: Date?,
        now: Date,
        hotDays: Int = defaultHotDays,
        coldDays: Int = defaultColdDays
    ) -> CacheActivity {
        guard let newestEntryDate else { return .warm }
        let age = now.timeIntervalSince(newestEntryDate)
        if age <= Double(hotDays) * .day { return .hot }
        if age >= Double(coldDays) * .day { return .cold }
        return .warm
    }
}

/// Write activity for one finding; never changes risk. The app unticks hot rows the user has not clicked.
public struct CacheActivityLabel: Sendable, Equatable {
    public let activity: CacheActivity
    public let newestEntryDate: Date?
    /// False when the sample was cut short, so a newer write may have been missed.
    public let isComplete: Bool

    public init(activity: CacheActivity, newestEntryDate: Date?, isComplete: Bool = true) {
        self.activity = activity
        self.newestEntryDate = newestEntryDate
        self.isComplete = isComplete
    }

    public func text(now: Date) -> String {
        guard let newestEntryDate else { return "Last write unknown" }
        let days = max(0, Int(now.timeIntervalSince(newestEntryDate) / .day))
        switch activity {
        case .hot: return "Written to recently"
        case .warm, .cold: return "Last written \(days) day\(days == 1 ? "" : "s") ago"
        }
    }
}

/// Newest mtime under a cache, within entry, depth and time limits; `atime` is unreliable on APFS.
public enum CacheActivitySampler {
    public static let defaultMaxEntries = 2_000
    public static let defaultMaxDepth = 2

    public struct Sample: Sendable, Equatable {
        public let newest: Date?
        public let sampledEntries: Int
        /// False when the cap or deadline stopped the walk early.
        public let isComplete: Bool
    }

    public static func sample(
        _ url: URL,
        maxEntries: Int = defaultMaxEntries,
        maxDepth: Int = defaultMaxDepth,
        deadline: Date,
        clock: () -> Date = { Date() }
    ) -> Sample {
        let key: URLResourceKey = .contentModificationDateKey
        var newest = (try? url.resourceValues(forKeys: [key, .isDirectoryKey]))?.contentModificationDate
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
              let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: [key, .isDirectoryKey], options: [.skipsPackageDescendants]
              ) else {
            return Sample(newest: newest, sampledEntries: 0, isComplete: true)
        }
        var count = 0
        for case let entry as URL in enumerator {
            guard count < maxEntries, clock() < deadline else {
                return Sample(newest: newest, sampledEntries: count, isComplete: false)
            }
            count += 1
            let values = try? entry.resourceValues(forKeys: [key, .isDirectoryKey])
            if let date = values?.contentModificationDate, date > (newest ?? .distantPast) { newest = date }
            if values?.isDirectory == true, enumerator.level >= maxDepth { enumerator.skipDescendants() }
        }
        return Sample(newest: newest, sampledEntries: count, isComplete: true)
    }
}

/// Labels `.safe`/`.review` cache findings with their write activity, DerivedData first, then largest first, within one
/// overall time budget.
public enum CacheActivityLabeler {
    public static let defaultBudgetSeconds: TimeInterval = 3
    public static let perFindingSeconds: TimeInterval = 0.25

    static let cacheCategories: Set<ScanCategory> = [
        .userCaches, .browserCaches, .developerPackageCaches, .developerSimulatorCaches,
        .designerCaches, .videoBuilderCaches, .aiToolCaches, .productivityCaches,
    ]

    /// Archives share DerivedData's category but are never rebuilt, so only DerivedData counts as a cache there.
    private static func isDerivedData(_ finding: ScanFinding, home: URL) -> Bool {
        finding.category == .developerBuildArtifacts
            && ScanPolicy.isXcodeDerivedData(URL(fileURLWithPath: finding.path), home: home)
    }

    public static func labels(
        for findings: [ScanFinding],
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        now: Date = Date(),
        budgetSeconds: TimeInterval = defaultBudgetSeconds,
        maxEntries: Int = CacheActivitySampler.defaultMaxEntries
    ) -> [String: CacheActivityLabel] {
        let overall = Date().addingTimeInterval(budgetSeconds)
        let cleanable = findings.filter { $0.riskLevel != .advanced }.sorted { $0.sizeBytes > $1.sizeBytes }
        var labels: [String: CacheActivityLabel] = [:]
        for finding in cleanable where isDerivedData(finding, home: home) {
            // A project built today must never stay ticked, so without an answer it counts as recent.
            let found = label(for: finding, now: now, overall: overall, maxEntries: maxEntries)
            labels[finding.path] = found?.newestEntryDate == nil ? unknownCountsAsRecent : found
        }
        for finding in cleanable where cacheCategories.contains(finding.category) {
            guard Date() < overall else { break }
            labels[finding.path] = label(for: finding, now: now, overall: overall, maxEntries: maxEntries)
        }
        // The cache of a browser in daily use must not stay ticked because it is large or the time ran out.
        for finding in cleanable where finding.category == .browserCaches && finding.riskLevel == .safe {
            if labels[finding.path]?.newestEntryDate == nil { labels[finding.path] = topLevelLabel(for: finding, now: now) }
        }
        return labels
    }

    /// From the folder and its direct children only: browsers add and remove entries all the time, which dates those folders.
    private static func topLevelLabel(for finding: ScanFinding, now: Date) -> CacheActivityLabel {
        let sample = CacheActivitySampler.sample(
            URL(fileURLWithPath: finding.path), maxEntries: topLevelEntries, maxDepth: 1,
            deadline: Date().addingTimeInterval(topLevelSeconds)
        )
        guard let newest = sample.newest else { return unknownCountsAsRecent }
        let activity = CacheActivityClassifier.classify(newestEntryDate: newest, now: now)
        return CacheActivityLabel(activity: activity, newestEntryDate: newest, isComplete: false)
    }

    private static let topLevelEntries = 200
    private static let topLevelSeconds: TimeInterval = 0.05

    private static let unknownCountsAsRecent = CacheActivityLabel(activity: .hot, newestEntryDate: nil, isComplete: false)

    /// Nil when the time ran out before the walk could give an answer.
    private static func label(
        for finding: ScanFinding, now: Date, overall: Date, maxEntries: Int
    ) -> CacheActivityLabel? {
        guard Date() < overall else { return nil }
        let deadline = min(overall, Date().addingTimeInterval(perFindingSeconds))
        let sample = CacheActivitySampler.sample(URL(fileURLWithPath: finding.path), maxEntries: maxEntries, deadline: deadline)
        let activity = CacheActivityClassifier.classify(newestEntryDate: sample.newest, now: now)
        // A cut-short walk can only prove recent writes; an older answer could hide a newer one.
        if !sample.isComplete, activity != .hot { return nil }
        return CacheActivityLabel(activity: activity, newestEntryDate: sample.newest, isComplete: sample.isComplete)
    }
}
