import Foundation

/// Removes caches written by Java/JVM build tools.
/// Gradle caches and wrapper distributions are `.safe` (always reconstructed from build scripts).
/// The Ivy2 cache is `.safe` too. Maven's local repository is `.review`, or size-only while it holds artifacts
/// without a record of a download, which may exist only on this Mac.
public struct JavaBuildCachesRule: ScanRule {
    public let id = "java-build-caches"
    public let title = "Java/JVM Build Caches"
    public let reason = "Java/JVM build tool cache (Gradle/Maven/Ivy — reconstructible from build scripts)"
    public let category: ScanCategory = .developerBuildArtifacts
    public let riskLevel: RiskLevel = .safe
    public let confidence: Double = 0.90

    public init() {}

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        let home = environment.homeDirectory

        let targets: [Target] = [
            Target(path: ".gradle/caches",
                   risk: .safe,
                   reason: "Gradle dependency and build cache (reconstructible)"),
            Target(path: ".gradle/wrapper/dists",
                   risk: .safe,
                   reason: "Gradle wrapper distribution archives (reconstructible)"),
            Self.mavenTarget(home: home),
            Target(path: ".ivy2/cache",
                   risk: .safe,
                   reason: "Ivy/SBT dependency cache (reconstructible)"),
        ]

        var findings: [ScanFinding] = []
        for target in targets {
            findings += ScanFindingBuilder.directoryFindings(
                at: home.appending(path: target.path),
                category: category,
                riskLevel: target.risk,
                reason: target.reason,
                confidence: confidence,
                sizeIndex: environment.sizeIndex
            )
        }
        return findings
    }

    private struct Target {
        let path: String
        let risk: RiskLevel
        let reason: String
    }

    private static func mavenTarget(home: URL) -> Target {
        let path = ".m2/repository"
        guard ScanPolicy.holdsLocalMavenArtifacts(home.appending(path: path)) else {
            return Target(path: path, risk: .review,
                          reason: "Maven local repository — review if you publish to it from this Mac (mvn install, sbt publishM2)")
        }
        return Target(path: path, risk: .advanced,
                      reason: "Size only: holds Maven artifacts with no record of a download, which may exist only on this Mac")
    }
}
