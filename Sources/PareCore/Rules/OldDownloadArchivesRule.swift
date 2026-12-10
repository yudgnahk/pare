import Foundation

/// Large archives at the top level of ~/Downloads unchanged for months. Explain-only for now:
/// an archive may be the only copy of something, so Pare does not offer to delete it.
public struct OldDownloadArchivesRule: ScanRule {
    public let id = "old-download-archives"
    public let title = "Old Archives in Downloads"
    public let reason = "Large archive in Downloads unchanged for months"
    public let category: ScanCategory = .diagnostics
    public let riskLevel: RiskLevel = .advanced
    public let confidence: Double = 0.8

    public static let defaultMinimumAllocatedBytes: Int64 = 200 * 1024 * 1024
    public static let minimumAgeDays = 90
    /// Each finding is a warning row in the diagnostics block, so only the largest few are listed.
    public static let maxFindings = 5
    public static let action = "Open or move it elsewhere if you still need it; otherwise delete it in Finder"
    static let archiveExtensions: Set<String> = [
        "zip", "tar", "tgz", "txz", "tbz2", "7z", "rar", "gz", "xz", "bz2", "zst",
    ]
    static let encryptedExtensions: Set<String> = ["gpg", "pgp", "age", "asc"]
    static let resourceKeys: [URLResourceKey] = [
        .isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
        .contentModificationDateKey, .creationDateKey, .addedToDirectoryDateKey,
    ]

    private let minimumAllocatedBytes: Int64
    private let now: @Sendable () -> Date

    public init(
        minimumAllocatedBytes: Int64 = defaultMinimumAllocatedBytes,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.minimumAllocatedBytes = minimumAllocatedBytes
        self.now = now
    }

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        let downloads = environment.homeDirectory.appending(path: "Downloads")
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: downloads, includingPropertiesForKeys: Self.resourceKeys, options: []
        ) else { return [] }
        let reference = now()
        let candidates = entries.compactMap { candidate(for: $0, now: reference) }
            .sorted { ($0.allocated, $1.url.path) > ($1.allocated, $0.url.path) }
        let shown = candidates.prefix(Self.maxFindings)
        let hidden = candidates.count - shown.count
        return shown.enumerated().map { index, entry in
            let more = hidden > 0 && index == shown.count - 1 ? " (+\(hidden) more)" : ""
            return finding(for: entry, suffix: more)
        }
    }

    private struct Candidate {
        let url: URL
        let allocated: Int64
        let lastTouched: Date
        let days: Int
    }

    private func candidate(for url: URL, now: Date) -> Candidate? {
        guard Self.isCandidateName(url.lastPathComponent),
              let values = try? url.resourceValues(forKeys: Set(Self.resourceKeys)),
              values.isSymbolicLink != true, values.isRegularFile == true,
              let allocated = (values.totalFileAllocatedSize ?? values.fileAllocatedSize).map(Int64.init),
              allocated > minimumAllocatedBytes,
              let lastTouched = Self.lastTouched(values) else { return nil }
        let days = Int(now.timeIntervalSince(lastTouched) / 86_400)
        guard days > Self.minimumAgeDays, !InstallerFileRule.isInstallerZip(at: url) else { return nil }
        return Candidate(url: url, allocated: allocated, lastTouched: lastTouched, days: days)
    }

    private func finding(for entry: Candidate, suffix: String) -> ScanFinding {
        let headline = "\"\(entry.url.lastPathComponent)\" in Downloads, unchanged for \(entry.days) days\(suffix)"
        return ScanFinding(
            category: category,
            riskLevel: riskLevel,
            reason: "\(headline) — \(Self.action)",
            path: entry.url.path,
            sizeBytes: entry.allocated,
            lastUsed: entry.lastTouched,
            confidence: confidence,
            annotations: [.explainOnly(action: Self.action)]
        )
    }

    /// Archive extension, no encryption suffix anywhere in the name, and no whole backup token.
    static func isCandidateName(_ name: String) -> Bool {
        let parts = name.lowercased().split(separator: ".").dropFirst().map(String.init)
        guard let last = parts.last, archiveExtensions.contains(last),
              !parts.contains(where: encryptedExtensions.contains) else { return false }
        return !ScanPolicy.hasBackupNameToken(name)
    }

    /// Newest of modification, creation and added-to-Downloads dates, so a fresh copy of an old file is not "old".
    static func lastTouched(_ values: URLResourceValues) -> Date? {
        [values.contentModificationDate, values.creationDate, values.addedToDirectoryDate].compactMap { $0 }.max()
    }
}
