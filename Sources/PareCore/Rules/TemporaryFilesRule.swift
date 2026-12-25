import Foundation

public struct TemporaryFilesRule: ScanRule {
    public let id = "temporary-files"
    public let title = "Temporary Files"
    public let reason = "Temporary file older than 3 days"
    public let category: ScanCategory = .temporaryFiles
    public let riskLevel: RiskLevel = .safe
    public let confidence: Double = 0.9
    public let startsEarly = true
    public init() {}

    public func targetDirectories(environment: ScanEnvironment) -> [URL] {
        [
            environment.tempDirectory,
            environment.homeDirectory.appending(path: "Library/Caches/TemporaryItems")
        ]
    }

    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool {
        // Age first: a date compare rejects fresh files before the per-file path string searches.
        guard ScanPolicy.passesMinimumAge(
            for: resourceValues,
            minimumAgeSeconds: ScanPolicy.defaultMinimumAgeSeconds(for: category)
        ) else { return false }

        let path = fileURL.path.lowercased()
        let temporaryMarkers = ["/tmp/", "/temp/", "temporaryitems", "diagnosticreports"]
        let matchesTempPath = temporaryMarkers.contains(where: { path.contains($0) }) || fileURL.lastPathComponent.lowercased().hasPrefix("tmp")

        return matchesTempPath && ScanPolicy.isLowImpactPath(fileURL)
    }
}
