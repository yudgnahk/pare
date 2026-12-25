import Foundation

/// VS Code workspace and history state that may hold project data; never installed extensions.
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
        ScanPolicy.containsAnyMarker(fileURL.path.lowercased(), ScanPolicy.vscodeReviewStateMarkers)
            && ScanPolicy.passesDeveloperReviewGates(fileURL, resourceValues: resourceValues, category: category)
    }
}
