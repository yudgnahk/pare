import Foundation

/// VS Code workspace/history state that may hold project-specific data.
/// Does **not** flag installed extensions under `~/.vscode/extensions/` —
/// those are live installs; only duplicate/old versions are handled separately.
public struct VSCodeReviewRequiredStateRule: ScanRule {
    public let id = "vscode-review-required-state"
    public let title = "VS Code State (Review Required)"
    public let reason = "VS Code workspace state or local history (review before removing)"
    public let category: ScanCategory = .developerPackageCaches
    public let riskLevel: RiskLevel = .review
    public let confidence: Double = 0.78
    public let startsEarly = true

    public init() {}

    public func targetDirectories(environment: ScanEnvironment) -> [URL] {
        [
            environment.homeDirectory.appending(path: "Library/Application Support/Code/User/workspaceStorage"),
            environment.homeDirectory.appending(path: "Library/Application Support/Code/User/History"),
        ]
    }

    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool {
        let path = fileURL.path.lowercased()

        let hasVscodeReviewMarker = ScanPolicy.containsAnyMarker(path, ScanPolicy.vscodeReviewStateMarkers)
        guard hasVscodeReviewMarker else {
            return false
        }

        guard ScanPolicy.matchesPersonaPath(fileURL, allowedMarkers: ScanPolicy.developerReviewPathMarkers) else {
            return false
        }

        let hasExcludedMarker = ScanPolicy.containsAnyMarker(path, ScanPolicy.developerReviewExclusionMarkers)
        guard !hasExcludedMarker else {
            return false
        }

        return ScanPolicy.passesMinimumAge(
            for: resourceValues,
            minimumAgeSeconds: ScanPolicy.defaultMinimumAgeSeconds(for: category)
        )
    }
}
