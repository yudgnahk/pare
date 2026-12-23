import Foundation

/// Reports Chromium website databases and autofill data untouched for 30 days, always `.review`.
/// History, cookies, sessions and Firefox profiles are left out: `CleanupEngine` never removes them.
public struct BrowserReviewDataRule: ScanRule {
    public let id = "browser-review-data"
    public let title = "Browser Website Data"
    public let reason = "Browser website or autofill data (personal data)"
    public let category: ScanCategory = .browserCaches
    public let riskLevel: RiskLevel = .review
    public let confidence: Double = 0.88

    public init() {}

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        let home = environment.homeDirectory
        var findings: [ScanFinding] = []

        // -- Chromium-based browsers --
        let chromiumBrowsers: [(String, String)] = [
            ("Library/Application Support/Google/Chrome", "Chrome"),
            ("Library/Application Support/BraveSoftware/Brave-Browser", "Brave"),
            ("Library/Application Support/Microsoft Edge", "Edge"),
            ("Library/Application Support/Arc/User Data", "Arc"),
            ("Library/Application Support/com.operasoftware.Opera", "Opera"),
        ]
        let chromiumFiles: [(String, String)] = [
            ("Default/Web Data", "autofill form data"),
            ("Default/IndexedDB", "IndexedDB"),
            ("Default/databases", "WebSQL databases"),
        ]
        for (browserBase, browserName) in chromiumBrowsers {
            for (relFile, dataType) in chromiumFiles {
                let relPath = "\(browserBase)/\(relFile)"
                let reason = "\(browserName) \(dataType)"
                findings += artifactFindings(
                    at: home.appending(path: relPath),
                    reason: reason,
                    sizeIndex: environment.sizeIndex
                )
            }
        }

        return findings
    }

    // MARK: - Private helpers

    private func artifactFindings(
        at url: URL,
        reason: String,
        sizeIndex: DirectorySizeIndex
    ) -> [ScanFinding] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }

        let resourceValues = try? url.resourceValues(forKeys: [.isDirectoryKey, .creationDateKey, .contentModificationDateKey])
        let isDir = resourceValues?.isDirectory ?? false
        let size = isDir ? sizeIndex.directorySize(url: url) : FileSystemUtils.fileSize(url: url)
        guard size > 0 else { return [] }

        let lastUsed = resourceValues.flatMap(ScanPolicy.effectiveAgeDate)

        if let date = lastUsed,
           Date().timeIntervalSince(date) < ScanPolicy.browserReviewDataMinAgeSeconds {
            return []
        }

        return [ScanFinding(
            category: category,
            riskLevel: riskLevel,
            reason: reason,
            path: url.path,
            sizeBytes: size,
            lastUsed: lastUsed,
            confidence: confidence
        )]
    }
}
