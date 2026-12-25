import Foundation

/// Caches of Slack, Zoom, Google Drive, Dropbox, Teams, OneDrive and Office (`.safe`).
/// Zoom's recordings folder is `.review`.
public struct ProductivityCachesRule: ScanRule {
    public let id = "productivity-caches"
    public let title = "Productivity App Caches"
    public let reason = "Productivity app cache (reconstructible on next launch)"
    public let category: ScanCategory = .productivityCaches
    public let riskLevel: RiskLevel = .safe
    public let confidence: Double = 0.92

    public init() {}

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        let home = environment.homeDirectory
        var findings: [ScanFinding] = []

        // -- Safe caches (3-day age gate) --
        let safePaths: [(String, String)] = [
            ("Library/Application Support/Slack/Cache", "Slack workspace cache"),
            ("Library/Application Support/Slack/CachedData", "Slack cached data"),
            ("Library/Caches/com.tinyspeck.slackmacgap", "Slack system cache"),
            ("Library/Caches/us.zoom.xos", "Zoom cache"),
            ("Library/Caches/com.google.drivefs.finderext", "Google Drive Finder extension cache"),
            ("Library/Caches/com.dropbox.client2", "Dropbox cache"),
            ("Library/Application Support/Microsoft/Teams/Cache", "Microsoft Teams cache"),
            ("Library/Caches/com.microsoft.teams2", "Microsoft Teams system cache"),
            ("Library/Caches/com.microsoft.teams", "Microsoft Teams legacy cache"),
            ("Library/Caches/com.microsoft.OneDrive-mac", "OneDrive cache"),
            ("Library/Caches/com.microsoft.Word", "Microsoft Word cache"),
            ("Library/Caches/com.microsoft.Excel", "Microsoft Excel cache"),
            ("Library/Caches/com.microsoft.Powerpoint", "Microsoft PowerPoint cache"),
            ("Library/Caches/com.microsoft.Outlook", "Microsoft Outlook cache"),
        ]
        for (relPath, reason) in safePaths {
            findings += ScanFindingBuilder.appDataFindings(
                at: home.appending(path: relPath),
                rule: self,
                riskLevel: .safe,
                reason: reason,
                minimumAgeSeconds: 3 * .day,
                size: environment.sizeIndex.directorySize(url:)
            )
        }

        // -- Review: Zoom cloud recordings folder (30-day age gate) --
        findings += ScanFindingBuilder.appDataFindings(
            at: home.appending(path: "Documents/Zoom"),
            rule: self,
            riskLevel: .review,
            reason: "Zoom cloud recordings folder",
            minimumAgeSeconds: 30 * .day,
            size: environment.sizeIndex.directorySize(url:)
        )

        return findings
    }
}
