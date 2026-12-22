import Foundation

/// Very large files and database dumps in the user's own folders, untouched for a month.
/// Explain-only: only the user knows whether a file is still needed.
public struct LargeFilesRule: ScanRule {
    public let id = "large-files"
    public let title = "Large Files"
    public let reason = "Large file untouched for a month"
    public let category: ScanCategory = .diagnostics
    public let riskLevel: RiskLevel = .advanced
    public let confidence: Double = 0.7

    public static let defaultLargeFileBytes: Int64 = 1024 * 1024 * 1024
    public static let defaultDumpBytes: Int64 = 200 * 1024 * 1024
    public static let minimumIdleDays = 30
    public static let maxFindings = 5
    static let searchFolders = ["Desktop", "Documents", "Downloads", "Movies"]
    static let maxDepth = 6
    static let entryBudget = 100_000
    static let timeBudget: TimeInterval = 10
    /// Redis snapshots and append-only files, SQL dumps, Postgres custom dumps.
    static let dumpSuffixes = [".rdb", ".aof", ".sql", ".sql.gz", ".sql.zst", ".dump", ".pgdump", ".bson"]
    static let skippedFolderNames: Set<String> = ["node_modules", "library"]

    public static let fileAction = "Open it, or move it to external storage if you no longer need it here"
    public static let dumpAction = "Delete the dump in Finder once you no longer need to restore it"

    private let largeFileBytes: Int64
    private let dumpBytes: Int64
    private let now: @Sendable () -> Date

    public init(
        largeFileBytes: Int64 = defaultLargeFileBytes,
        dumpBytes: Int64 = defaultDumpBytes,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.largeFileBytes = largeFileBytes
        self.dumpBytes = dumpBytes
        self.now = now
    }

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        await scan(environment: environment).findings
    }

    public func customScanResult(environment: ScanEnvironment) async throws -> ScanRuleResult? {
        await scan(environment: environment)
    }

    private struct Candidate {
        let url: URL
        let bytes: Int64
        let lastTouched: Date
        let days: Int
        let isDump: Bool
    }

    private func scan(environment: ScanEnvironment) async -> ScanRuleResult {
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
            .contentModificationDateKey, .creationDateKey, .addedToDirectoryDateKey,
        ]
        let reference = now()
        let deadline = Date().addingTimeInterval(Self.timeBudget)
        var visited = 0
        var cut = false
        var candidates: [Candidate] = []
        for folder in Self.searchFolders.map({ environment.homeDirectory.appending(path: $0) }) {
            guard let walker = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            while let url = walker.nextObject() as? URL {
                visited += 1
                guard visited <= Self.entryBudget, Date() < deadline, !Task.isCancelled else {
                    cut = true
                    break
                }
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else { continue }
                if values.isDirectory == true {
                    let name = url.lastPathComponent.lowercased()
                    if walker.level >= Self.maxDepth || Self.skippedFolderNames.contains(name)
                        || ScanPolicy.neverCleanVMBundleExtensions.contains(where: name.hasSuffix)
                        || ScanPolicy.isNeverCleanPath(url) {
                        walker.skipDescendants()
                    }
                    continue
                }
                guard values.isRegularFile == true,
                      let bytes = (values.totalFileAllocatedSize ?? values.fileAllocatedSize).map(Int64.init) else { continue }
                let isDump = Self.isDatabaseDump(url.lastPathComponent)
                guard bytes >= (isDump ? dumpBytes : largeFileBytes),
                      let touched = OldDownloadArchivesRule.lastTouched(values) else { continue }
                let days = Int(reference.timeIntervalSince(touched) / 86_400)
                guard days >= Self.minimumIdleDays else { continue }
                candidates.append(Candidate(url: url, bytes: bytes, lastTouched: touched, days: days, isDump: isDump))
            }
            if cut { break }
        }

        let sorted = candidates.sorted { ($0.bytes, $1.url.path) > ($1.bytes, $0.url.path) }
        let shown = sorted.prefix(Self.maxFindings)
        let hidden = sorted.count - shown.count
        let findings = shown.enumerated().map { index, entry in
            let more = hidden > 0 && index == shown.count - 1 ? " (+\(hidden) more)" : ""
            let action = entry.isDump ? Self.dumpAction : Self.fileAction
            let kind = entry.isDump ? "Database dump" : "Large file"
            return ScanFinding(
                category: category,
                riskLevel: riskLevel,
                reason: "\(kind) \"\(entry.url.lastPathComponent)\" untouched for \(entry.days) days\(more) — \(action)",
                path: entry.url.path,
                sizeBytes: entry.bytes,
                lastUsed: entry.lastTouched,
                confidence: confidence,
                annotations: [.explainOnly(action: action)]
            )
        }
        return ScanRuleResult(
            findings: findings,
            incompleteMessage: cut && !Task.isCancelled ? "Stopped early (time or entry budget); some large files may be missing." : nil
        )
    }

    static func isDatabaseDump(_ name: String) -> Bool {
        let lower = name.lowercased()
        return dumpSuffixes.contains { lower.hasSuffix($0) }
    }
}
