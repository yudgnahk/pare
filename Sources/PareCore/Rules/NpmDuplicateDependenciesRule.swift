import Foundation

/// Large `node_modules` of npm projects. Explain-only: deleting them frees space only until the next
/// install, while pnpm would keep one shared copy of each package.
public struct NpmDuplicateDependenciesRule: ScanRule {
    public let id = "npm-duplicate-dependencies"
    public let title = "npm Projects"
    public let reason = "npm keeps a full copy of every package per project"
    public let category: ScanCategory = .diagnostics
    public let riskLevel: RiskLevel = .advanced
    public let confidence: Double = 0.7

    public static let defaultMinimumBytes: Int64 = 200 * 1024 * 1024
    /// Each finding is a warning row in the diagnostics block, so only the largest few are listed.
    public static let maxFindings = 5
    public static let action = "Switching this project to pnpm shares one package store"

    static let secondLine = "pnpm would share one package store."

    private let rootsProvider: @Sendable () async -> [URL]
    private let minimumBytes: Int64

    public init(
        rootsProvider: (@Sendable () async -> [URL])? = nil,
        minimumBytes: Int64 = defaultMinimumBytes
    ) {
        self.rootsProvider = rootsProvider ?? {
            await ProjectRootDiscovery.shared.discoverIfNeeded()
            let discovered = await ProjectRootDiscovery.shared.confirmedRoots()
            return discovered + ProjectScanPathStore.shared.paths.map { URL(fileURLWithPath: $0) }
        }
        self.minimumBytes = minimumBytes
    }

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        var seen = Set<String>()
        var candidates: [ExplainOnlyCandidate] = []
        for project in await projects() where !Task.isCancelled {
            let modules = project.appending(path: "node_modules")
            guard seen.insert(modules.standardizedFileURL.path).inserted, Self.isNpmManaged(project: project) else { continue }
            let sized = environment.sizeIndex.directorySizeResult(url: modules)
            guard sized.bytes >= minimumBytes else { continue }
            candidates.append(ExplainOnlyCandidate(
                url: modules, bytes: sized.bytes, headline: "\"\(project.lastPathComponent)\" uses npm",
                action: Self.action, isSizeComplete: sized.isComplete,
                brief: DiagnosticBrief(
                    kind: .npmDuplicateDependencies, title: "\(project.lastPathComponent) uses npm",
                    fact: DiagnosticBrief.sizeFact(bytes: sized.bytes, isComplete: sized.isComplete), secondLine: Self.secondLine
                ),
                button: .revealInFinder(path: modules.path)
            ))
        }
        return ExplainOnlyFindings.largest(candidates, limit: Self.maxFindings, rule: self)
    }

    /// Each root, plus its direct children so a folder of projects added in Settings is covered.
    private func projects() async -> [URL] {
        await rootsProvider().flatMap { root -> [URL] in
            let children = (try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]
            )) ?? []
            let folders = children.filter {
                let values = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return values?.isDirectory == true && values?.isSymbolicLink != true && $0.lastPathComponent != "node_modules"
            }
            return [root] + folders.sorted { $0.path < $1.path }
        }
    }

    /// An npm lockfile, no pnpm lockfile, and a real `node_modules` that pnpm did not lay out.
    static func isNpmManaged(project: URL) -> Bool {
        let fm = FileManager.default
        let modules = project.appending(path: "node_modules")
        guard fm.fileExists(atPath: project.appending(path: "package-lock.json").path),
              !fm.fileExists(atPath: project.appending(path: "pnpm-lock.yaml").path),
              let values = try? modules.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true else { return false }
        return !fm.fileExists(atPath: modules.appending(path: ".pnpm").path)
            && !fm.fileExists(atPath: modules.appending(path: ".modules.yaml").path)
    }
}
