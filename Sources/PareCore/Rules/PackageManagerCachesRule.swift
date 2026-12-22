import Foundation

/// Reconstructible package-manager download/extract caches reported as **whole
/// folders** (one finding per cache root or npx extract), not per-file noise.
/// Folders holding installed tools (npx, pnpm dlx) are `.review`: a tool can keep the user's data beside its code.
public struct PackageManagerCachesRule: ScanRule {
    public let id = "package-manager-caches"
    public let title = "Package Manager Caches"
    public let reason = "Package manager download/extract cache (reconstructible on demand)"
    public let category: ScanCategory = .developerPackageCaches
    public let riskLevel: RiskLevel = .safe
    public let confidence: Double = 0.95

    static let installedToolsReason = "Tools installed by npx or pnpm dlx — some keep your data here, so check first"

    public init() {}

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        let home = environment.homeDirectory
        var findings: [ScanFinding] = []

        let wholeRoots: [(path: String, reason: String)] = [
            (".npm/_cacache", "npm download cache (_cacache) — reconstructible"),
            ("Library/Caches/Yarn", "Yarn download cache — reconstructible"),
            ("Library/Caches/pnpm", "pnpm download cache — reconstructible"),
            ("Library/Caches/CocoaPods", "CocoaPods download cache — reconstructible"),
            ("Library/Caches/org.swift.swiftpm", "SwiftPM download cache — reconstructible"),
            (".bun/install/cache", "Bun install cache — reconstructible"),
        ]

        for entry in wholeRoots {
            let url = home.appending(path: entry.path)
            let holdsTools = ScanPolicy.holdsInstalledTools(url)
            findings += ScanFindingBuilder.directoryFindings(
                at: url,
                category: category,
                riskLevel: holdsTools ? .review : riskLevel,
                reason: holdsTools ? Self.installedToolsReason : entry.reason,
                confidence: confidence,
                sizeIndex: environment.sizeIndex
            )
        }

        // npx keeps one extract tree per package invocation hash — report each as a unit.
        let npxRoot = home.appending(path: ".npm/_npx")
        if FileManager.default.fileExists(atPath: npxRoot.path),
           let children = try? FileManager.default.contentsOfDirectory(
               at: npxRoot,
               includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
               options: [.skipsHiddenFiles]
           ) {
            for child in children {
                guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                findings += ScanFindingBuilder.directoryFindings(
                    at: child,
                    category: category,
                    riskLevel: .review,
                    reason: Self.installedToolsReason,
                    confidence: confidence,
                    sizeIndex: environment.sizeIndex
                )
            }
        }

        return findings
    }
}
