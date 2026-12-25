import Foundation
import PareCore

extension CleanReview {
    /// The dependency folders a clean takes, and the commands that bring them back.
    struct Dependencies: Equatable, Sendable {
        let part: CleanupRouteTotals.Part
        /// The command most folders need first.
        let restoreCommands: [String]
    }

    /// Nil when the clean takes none; the commands come from the findings, never from the disk.
    var dependencies: Dependencies? {
        let folders = findings.filter { $0.category == .projectArtifacts && ReviewPicks.kind(ofFolder: $0.path) != nil }
        guard !folders.isEmpty else { return nil }
        let uses = Dictionary(
            folders.compactMap { ScanPolicy.projectDependencyRestoreCommand(inReason: $0.reason) }.map { ($0, 1) },
            uniquingKeysWith: +
        )
        return Dependencies(
            part: CleanupRouteTotals(findings: folders, route: route(for:)).whole,
            restoreCommands: uses.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
        )
    }
}
