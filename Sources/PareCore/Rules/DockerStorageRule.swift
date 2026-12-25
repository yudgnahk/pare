import Foundation

/// Docker Desktop logs only.
/// Never the VM disk under `data/vms/`: it holds images and volumes, and only `docker system prune` may shrink it.
public struct DockerStorageRule: ScanRule {
    public let id = "docker-storage"
    public let title = "Docker Desktop Logs"
    public let reason = "Docker Desktop log files"
    public let category: ScanCategory = .developerPackageCaches
    public let riskLevel: RiskLevel = .safe
    public let confidence: Double = 0.90

    public init() {}

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        let home = environment.homeDirectory
        var findings: [ScanFinding] = []

        // Logs only — never the vms/ tree.
        let safeLogPaths: [(String, String)] = [
            ("Library/Containers/com.docker.docker/Data/log", "Docker Desktop daemon logs"),
            ("Library/Group Containers/group.com.docker/log", "Docker Desktop UI logs"),
        ]
        for (relPath, reason) in safeLogPaths {
            let url = home.appending(path: relPath)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            // Belt-and-suspenders if path layout ever changes.
            guard !ScanPolicy.isDockerNeverDeletePath(url) else { continue }

            let size = environment.sizeIndex.directorySize(url: url)
            guard size > 0 else { continue }
            let resourceValues = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            let lastUsed = resourceValues?.contentModificationDate

            if let date = lastUsed,
               Date().timeIntervalSince(date) < ScanPolicy.defaultCacheMinAgeSeconds {
                continue
            }

            findings.append(ScanFinding(
                category: category,
                riskLevel: .safe,
                reason: reason,
                path: url.path,
                sizeBytes: size,
                lastUsed: lastUsed,
                confidence: confidence
            ))
        }

        return findings
    }
}
