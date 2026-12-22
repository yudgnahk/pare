import Foundation
import PareCore

/// Says how the engine would remove a finding, so the text shown before a clean matches what the clean does.
struct CleanupRouter: Sendable {
    /// Passed to every `CleanupEngine` clean call and used here, so the two cannot differ.
    let deletesCachesPermanently: Bool
    /// Must be the engine's `homeDirectory`; both default to the user's home.
    let homeDirectory: URL

    init(
        deletesCachesPermanently: Bool = true,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.deletesCachesPermanently = deletesCachesPermanently
        self.homeDirectory = homeDirectory
    }

    func route(for finding: ScanFinding) -> DeletionRoute {
        deletesCachesPermanently ? ScanPolicy.deletionRoute(for: finding, home: homeDirectory) : .trash
    }

    /// Paths routed `.permanent`; run it off the main actor, a scan can hold tens of thousands of findings.
    func permanentPaths(in findings: [ScanFinding]) -> Set<String> {
        Set(findings.filter { route(for: $0) == .permanent }.map(\.path))
    }

    func totals(for findings: [ScanFinding]) -> CleanupRouteTotals {
        CleanupRouteTotals(findings: findings, route: route(for:))
    }
}
