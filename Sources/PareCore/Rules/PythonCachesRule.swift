import Foundation

/// Download caches of pip, Poetry and pyenv; `UvCacheRule` owns uv.
/// Never Poetry's `virtualenvs`, which sits beside its downloads, or pyenv's installed `versions`.
public struct PythonCachesRule: ScanRule {
    public let id = "python-caches"
    public let title = "Python Package Manager Caches"
    public let reason = "Python package manager download cache (always reconstructible)"
    public let category: ScanCategory = .developerPackageCaches
    public let riskLevel: RiskLevel = .safe
    public let confidence: Double = 0.95

    public init() {}

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        let home = environment.homeDirectory
        let lib = home.appending(path: "Library/Caches")
        let targets: [URL] = [
            lib.appending(path: "pip"),
            home.appending(path: ".pyenv/cache"),
        ] + ScanPolicy.poetryDownloadFolderNames.map { lib.appending(path: "pypoetry/\($0)") }

        var findings: [ScanFinding] = []
        for target in targets where !ScanPolicy.isProtectedUserDataPath(target) {
            findings += ScanFindingBuilder.directoryFindings(
                at: target,
                category: category,
                riskLevel: riskLevel,
                reason: reason,
                confidence: confidence,
                sizeIndex: environment.sizeIndex
            )
        }
        return findings
    }
}
