import Foundation

/// Older copies of an app that is also installed in a newer version, matched by bundle ID in `/Applications` and
/// `~/Applications` (depth 1). `.safe` only when `ScanPolicy.oldAppCopyRefusal` has no objection, else `.advanced`:
/// the engine refuses such a copy whatever its label, so it must never be tickable or counted.
public struct StaleAppVersionRule: ScanRule {
    public let id = "stale-app-version"
    public let title = "Duplicate App Versions"
    public let reason = "Older version of an app already installed in a newer version"
    public let category: ScanCategory = .applications
    public let riskLevel: RiskLevel = .safe
    public let confidence: Double = 0.85

    private let runningExecutables: any RunningExecutablesProviding
    private let newerCopyCheck: NewerAppCopyCheck

    public init(
        runningExecutables: any RunningExecutablesProviding = LibprocRunningExecutablesProvider(),
        newerCopyCheck: NewerAppCopyCheck = .system
    ) {
        self.runningExecutables = runningExecutables
        self.newerCopyCheck = newerCopyCheck
    }

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    /// Directories scanned at depth 1 for `.app` bundles.
    public func scanDirectories(environment: ScanEnvironment) -> [URL] {
        environment.applicationDirectories
    }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        let directories = scanDirectories(environment: environment)
        let pairs = Self.olderCopies(in: InstalledAppCopy.all(in: directories))
        guard !pairs.isEmpty else { return [] }
        let executables = await runningExecutables.runningExecutablePaths()
        var findings: [ScanFinding] = []
        for (older, newest) in pairs {
            guard !Task.isCancelled else { break }
            let refusal = await ScanPolicy.oldAppCopyRefusal(
                older.url, applicationDirectories: directories, runningExecutables: executables,
                newerCopyCheck: newerCopyCheck, commandLinks: environment.commandLinkSources
            )
            findings.append(finding(older, newest: newest, refusal: refusal, sizeIndex: environment.sizeIndex))
        }
        return findings
    }

    /// Every copy whose build number sorts below the newest of its bundle ID. Copies without an ID are left out:
    /// a similar name does not prove two bundles are the same app.
    private static func olderCopies(
        in copies: [InstalledAppCopy]
    ) -> [(older: InstalledAppCopy, newest: InstalledAppCopy)] {
        let groups = Dictionary(grouping: copies.filter { $0.bundleID != nil }) { $0.bundleID ?? "" }
        var pairs: [(older: InstalledAppCopy, newest: InstalledAppCopy)] = []
        for (_, group) in groups.sorted(by: { $0.key < $1.key }) {
            guard let newest = group.max(by: isLowerBuild) else { continue }
            for older in group where !older.buildVersion.isEmpty && isLowerBuild(older, newest) {
                pairs.append((older: older, newest: newest))
            }
        }
        return pairs
    }

    private static func isLowerBuild(_ lhs: InstalledAppCopy, _ rhs: InstalledAppCopy) -> Bool {
        FileSystemUtils.compareVersionStrings(lhs.buildVersion, rhs.buildVersion) == .orderedAscending
    }

    private func finding(
        _ older: InstalledAppCopy,
        newest: InstalledAppCopy,
        refusal: OldAppCopyRefusal?,
        sizeIndex: DirectorySizeIndex
    ) -> ScanFinding {
        let name = older.url.deletingPathExtension().lastPathComponent
        let kept = refusal.map { " — kept: \($0.reason)" } ?? ""
        return ScanFinding(
            category: category,
            riskLevel: refusal == nil ? riskLevel : .advanced,
            reason: "\(reason) (\(name) \(older.buildVersion), superseded by \(newest.buildVersion))\(kept)",
            path: older.url.path,
            sizeBytes: sizeIndex.directorySize(url: older.url),
            lastUsed: try? older.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
            confidence: confidence
        )
    }
}
