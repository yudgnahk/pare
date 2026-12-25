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

    private let list: KnownFolderAccess.Lister

    /// `list` is injected so tests can deny a folder without touching permissions.
    public init(list: @escaping KnownFolderAccess.Lister = KnownFolderAccess.fileSystemLister) {
        self.list = list
    }

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScanResult(environment: ScanEnvironment) async throws -> ScanRuleResult? {
        ScanRuleResult(
            findings: await customScan(environment: environment) ?? [],
            unreadablePaths: KnownFolderAccess.deniedChromiumPaths(home: environment.homeDirectory, list: list)
        )
    }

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
                findings += ScanFindingBuilder.appDataFindings(
                    at: home.appending(path: relPath),
                    rule: self,
                    riskLevel: riskLevel,
                    reason: reason,
                    minimumAgeSeconds: ScanPolicy.browserReviewDataMinAgeSeconds,
                    size: { Self.size(of: $0, sizeIndex: environment.sizeIndex) }
                )
            }
        }

        return findings
    }

    // MARK: - Private helpers

    /// `Web Data` is a single file, the other stores are folders.
    private static func size(of url: URL, sizeIndex: DirectorySizeIndex) -> Int64 {
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        return isFolder ? sizeIndex.directorySize(url: url) : FileSystemUtils.fileSize(url: url)
    }
}
