import Foundation

public protocol ScanRule: Sendable {
    var id: String { get }
    var title: String { get }
    /// Short human-readable explanation of why files matched by this rule are flagged.
    /// Shown in CLI output and app tooltips. Example: "Xcode build artefacts".
    var reason: String { get }
    var category: ScanCategory { get }
    var riskLevel: RiskLevel { get }
    var confidence: Double { get }

    /// True for rules that take seconds: they start first, so none of them is still running alone at the end.
    var startsEarly: Bool { get }

    /// Runs before any rule of a scan: rules run side by side, so state other rules read must be ready by then.
    func prepare(environment: ScanEnvironment) async

    func targetDirectories(environment: ScanEnvironment) -> [URL]
    func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool

    /// Rules that need directory-level reasoning (e.g. comparing versions across
    /// sibling directories) can override this to produce findings directly.
    /// When a non-nil value is returned, `targetDirectories` and `include` are
    /// NOT called by `ScanRunner` for this rule.
    func customScan(environment: ScanEnvironment) async -> [ScanFinding]?

    /// Throwing variant invoked by `ScanRunner` (R1.2). Rules whose scan can fail
    /// meaningfully override this so "rule failed" is distinguishable from
    /// "rule found nothing" — failures surface as `ScanReport.ruleFailures`.
    func customScanThrowing(environment: ScanEnvironment) async throws -> [ScanFinding]?

    /// Invoked by `ScanRunner`. Rules that can stop early (e.g. a time budget) override this
    /// to return their partial findings with a notice instead of looking complete.
    func customScanResult(environment: ScanEnvironment) async throws -> ScanRuleResult?
}

/// Findings from a custom scan, plus a notice when the rule stopped before covering everything.
public struct ScanRuleResult: Sendable {
    public let findings: [ScanFinding]
    public let incompleteMessage: String?

    public init(findings: [ScanFinding], incompleteMessage: String? = nil) {
        self.findings = findings
        self.incompleteMessage = incompleteMessage
    }
}

public extension ScanRule {
    var startsEarly: Bool { false }

    func prepare(environment: ScanEnvironment) async {}

    /// Default: use the standard per-file traversal path.
    func customScan(environment: ScanEnvironment) async -> [ScanFinding]? { nil }

    /// Default: delegate to the non-throwing `customScan`.
    func customScanThrowing(environment: ScanEnvironment) async throws -> [ScanFinding]? {
        await customScan(environment: environment)
    }

    /// Default: a complete result wrapping `customScanThrowing`.
    func customScanResult(environment: ScanEnvironment) async throws -> ScanRuleResult? {
        try await customScanThrowing(environment: environment).map { ScanRuleResult(findings: $0) }
    }
}

public struct ScanEnvironment: Sendable {
    public let homeDirectory: URL
    public let tempDirectory: URL
    /// Memoized directory sizing shared by all rules within one scan.
    /// `ScanRunner.run` swaps in a fresh index per run via `withFreshSizeIndex()`
    /// so sizes are never reused across scans.
    public let sizeIndex: DirectorySizeIndex
    /// Folder listings shared by all rules within one scan; fresh per run, like `sizeIndex`.
    public let listings = DirectoryListingIndex()
    /// Machine-wide application directories scanned by app-level rules.
    ///
    /// Injectable because a hardcoded absolute `/Applications` escapes an injected
    /// fake home and scans the real machine — which made integration tests depend on
    /// whatever the host had installed (CI runners ship several Xcode versions, so
    /// `StaleAppVersionRule` legitimately reported them and the suite failed there).
    /// Rules must take system roots from here, never from a literal.
    public let systemApplicationDirectories: [URL]
    /// Machine-wide folders of command-line tools, whose symlinks can point into an old version.
    public let systemCommandDirectories: [URL]

    public static let defaultSystemApplicationDirectories: [URL] = [
        URL(fileURLWithPath: "/Applications")
    ]

    public static let defaultSystemCommandDirectories: [URL] = [
        URL(fileURLWithPath: "/usr/local/bin"), URL(fileURLWithPath: "/opt/homebrew/bin"),
    ]

    public var commandLinkSources: CommandLinkSources {
        CommandLinkSources(home: homeDirectory, systemCommandDirectories: systemCommandDirectories)
    }

    /// Where a user's apps live: the machine-wide folders plus `~/Applications`.
    public var applicationDirectories: [URL] {
        systemApplicationDirectories + [homeDirectory.appending(path: "Applications")]
    }

    public init(
        homeDirectory: URL,
        tempDirectory: URL = FileManager.default.temporaryDirectory,
        sizeIndex: DirectorySizeIndex = DirectorySizeIndex(),
        systemApplicationDirectories: [URL] = ScanEnvironment.defaultSystemApplicationDirectories,
        systemCommandDirectories: [URL] = ScanEnvironment.defaultSystemCommandDirectories
    ) {
        self.homeDirectory = homeDirectory
        self.tempDirectory = tempDirectory
        self.sizeIndex = sizeIndex
        self.systemApplicationDirectories = systemApplicationDirectories
        self.systemCommandDirectories = systemCommandDirectories
    }

    public static func current() -> ScanEnvironment {
        ScanEnvironment(homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
    }

    /// Copy of this environment with an empty size index (per-scan memoization).
    public func withFreshSizeIndex() -> ScanEnvironment {
        ScanEnvironment(
            homeDirectory: homeDirectory,
            tempDirectory: tempDirectory,
            sizeIndex: DirectorySizeIndex(),
            systemApplicationDirectories: systemApplicationDirectories,
            systemCommandDirectories: systemCommandDirectories
        )
    }
}

/// Traversal output including the locations that could not be read (R1.3).
public struct TraversalResult: Sendable {
    public let files: [ScannedFile]
    /// Paths (files or directories) skipped because of permission/read errors.
    public let unreadablePaths: Set<String>

    public init(files: [ScannedFile], unreadablePaths: Set<String> = []) {
        self.files = files
        self.unreadablePaths = unreadablePaths
    }
}

public protocol FileTraversing: Sendable {
    func collectFiles(in directories: [URL]) async -> [ScannedFile]

/// Like `collectFiles`, but also reports unreadable locations so callers can
    /// distinguish "empty" from "not allowed to look" (R1.3 / Full Disk Access).
    func collectFilesReportingErrors(in directories: [URL]) async -> TraversalResult

    /// Single-directory variant. Implementations that fan out over a task group
    /// in the array overload should provide a direct path here so per-directory
    /// callers (e.g. `CachedFileTraversal`) don't pay for a one-child group.
    func collectFiles(in directory: URL) async -> [ScannedFile]

    /// Single-directory variant of `collectFilesReportingErrors` — same
    /// no-task-group rationale as the single-directory `collectFiles`.
    func collectFilesReportingErrors(in directory: URL) async -> TraversalResult
}

public extension FileTraversing {
    /// Default: no diagnostics — implementations that can observe permission
    /// errors override this.
    func collectFilesReportingErrors(in directories: [URL]) async -> TraversalResult {
        TraversalResult(files: await collectFiles(in: directories))
    }

    /// Default: forward to the array overload (correct for any conformer).
    func collectFilesReportingErrors(in directory: URL) async -> TraversalResult {
        await collectFilesReportingErrors(in: [directory])
    }

    /// Default: forward to the array overload (correct for any conformer).
    func collectFiles(in directory: URL) async -> [ScannedFile] {
        await collectFiles(in: [directory])
    }
}
