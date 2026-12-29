import Foundation

/// Go toolchains fetched by `GOTOOLCHAIN` into the module cache, and `golang.org/dl` SDKs in `~/sdk`.
/// Explain-only: a project may pin any of them, and module-cache files are Go's to remove.
public struct GoToolchainsRule: ScanRule {
    public let id = "go-toolchains"
    public let title = "Extra Go Toolchains"
    public let reason = "Older Go toolchain kept on disk"
    public let category: ScanCategory = .diagnostics
    public let riskLevel: RiskLevel = .advanced
    public let confidence: Double = 0.8

    public static let defaultMinimumBytes: Int64 = 100 * 1024 * 1024
    static let toolchainPrefix = "toolchain@v0.0.1-go"
    public static let moduleCacheAction = "`go clean -modcache` removes them with all cached modules"
    public static func sdkAction(for name: String) -> String {
        "Delete ~/sdk/\(name) in Finder if no project uses \(name)"
    }

    static let moduleCacheCommand = "go clean -modcache"
    static let moduleCacheSecondLine = "Also removes every cached module."

    private let environment: [String: String]
    private let minimumBytes: Int64

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        minimumBytes: Int64 = defaultMinimumBytes
    ) {
        self.environment = environment
        self.minimumBytes = minimumBytes
    }

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment scan: ScanEnvironment) async -> [ScanFinding]? {
        var findings: [ScanFinding] = []
        let golangOrg = moduleCache(home: scan.homeDirectory).appending(path: "golang.org")
        let toolchains = FileSystemUtils.realSubdirectories(of: golangOrg)
            .compactMap { url in Self.toolchainVersion(url.lastPathComponent).map { (url, $0) } }
        let olderToolchains = Self.allButNewest(toolchains)
        if !olderToolchains.isEmpty {
            let sizes = olderToolchains.map { scan.sizeIndex.directorySizeResult(url: $0.0) }
            let bytes = sizes.reduce(0) { $0 + $1.bytes }
            if bytes >= minimumBytes {
                let names = olderToolchains.map { "go\($0.1.joined(separator: "."))" }.joined(separator: ", ")
                findings.append(finding(
                    reason: "\(olderToolchains.count) older Go toolchains in the module cache (\(names))",
                    path: golangOrg, bytes: bytes, complete: sizes.allSatisfy(\.isComplete), action: Self.moduleCacheAction,
                    title: olderToolchains.count == 1 ? "1 older Go toolchain" : "\(olderToolchains.count) older Go toolchains",
                    secondLine: Self.moduleCacheSecondLine, button: .copyCommand(Self.moduleCacheCommand)
                ))
            }
        }
        let sdks = FileSystemUtils.realSubdirectories(of: scan.homeDirectory.appending(path: "sdk"))
            .compactMap { url in Self.sdkVersion(url.lastPathComponent).map { (url, $0) } }
        for (url, _) in Self.allButNewest(sdks) {
            let sized = scan.sizeIndex.directorySizeResult(url: url)
            guard sized.bytes >= minimumBytes else { continue }
            let name = url.lastPathComponent
            findings.append(finding(
                reason: "Older Go SDK ~/sdk/\(name)", path: url, bytes: sized.bytes, complete: sized.isComplete,
                action: Self.sdkAction(for: name), title: "Go SDK \(name)", button: .revealInFinder(path: url.path)
            ))
        }
        return findings
    }

    private func finding(
        reason: String, path: URL, bytes: Int64, complete: Bool, action: String,
        title: String, secondLine: String? = nil, button: DiagnosticAction
    ) -> ScanFinding {
        let brief = DiagnosticBrief(
            kind: .goToolchains, title: title, fact: DiagnosticBrief.sizeFact(bytes: bytes, isComplete: complete), secondLine: secondLine
        )
        return ScanFinding(
            category: category,
            riskLevel: riskLevel,
            reason: "\(reason) — \(action)",
            path: path.path,
            sizeBytes: bytes,
            lastUsed: nil,
            confidence: confidence,
            annotations: [.explainOnly(action: action), .noteAction(button), .brief(brief)],
            isSizeComplete: complete
        )
    }

    /// `GOMODCACHE`, else the first `GOPATH` entry's `pkg/mod`, else `~/go/pkg/mod`; absolute values only.
    func moduleCache(home: URL) -> URL {
        if let modcache = environment["GOMODCACHE"], modcache.hasPrefix("/") { return URL(fileURLWithPath: modcache) }
        if let gopath = environment["GOPATH"]?.split(separator: ":").first.map(String.init), gopath.hasPrefix("/") {
            return URL(fileURLWithPath: gopath).appending(path: "pkg/mod")
        }
        return home.appending(path: "go/pkg/mod")
    }

    /// `toolchain@v0.0.1-go1.21.13.darwin-arm64` → `["1", "21", "13"]`.
    static func toolchainVersion(_ name: String) -> [String]? {
        guard name.hasPrefix(toolchainPrefix) else { return nil }
        let rest = name.dropFirst(toolchainPrefix.count).split(separator: ".").map(String.init)
        let numbers = rest.prefix { Int($0) != nil }
        return numbers.count >= 2 ? Array(numbers) : nil
    }

    /// `go1.22.3` → `["1", "22", "3"]`.
    static func sdkVersion(_ name: String) -> [String]? {
        guard name.hasPrefix("go") else { return nil }
        let parts = name.dropFirst(2).split(separator: ".").map(String.init)
        return parts.count >= 2 && parts.allSatisfy({ Int($0) != nil }) ? parts : nil
    }

    static func allButNewest(_ items: [(URL, [String])]) -> [(URL, [String])] {
        let sorted = items.sorted { lhs, rhs in
            let l = lhs.1.compactMap { Int($0) }, r = rhs.1.compactMap { Int($0) }
            return l.lexicographicallyPrecedes(r) || (l == r && lhs.0.path < rhs.0.path)
        }
        return Array(sorted.dropLast())
    }
}
