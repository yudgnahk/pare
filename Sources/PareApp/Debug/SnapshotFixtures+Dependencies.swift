#if DEBUG
import Foundation
import PareCore

/// Invented projects with dependency folders, for the review picks and the Review's reinstall line.
extension SnapshotFixtures {
    private struct Folder {
        let project: String
        let name: String
        let megabytes: Int64
        /// Days since the last edit; nil when nobody could find out.
        let idleDays: Double?
        let command: String
    }

    private static let dependencyFolders: [Folder] = [
        Folder(project: "atlas", name: "node_modules", megabytes: 1_240, idleDays: 104, command: "pnpm install"),
        Folder(project: "harbor", name: "node_modules", megabytes: 910, idleDays: 41, command: "pnpm install"),
        Folder(project: "lagoon", name: "node_modules", megabytes: 760, idleDays: 18, command: "npm ci"),
        Folder(project: "pier", name: ".venv", megabytes: 640, idleDays: 33, command: "uv sync"),
        Folder(project: "quay", name: "node_modules", megabytes: 520, idleDays: 0.2, command: "npm ci"),
        Folder(project: "reef", name: ".venv", megabytes: 310, idleDays: nil, command: "uv sync"),
        Folder(project: "dune", name: "node_modules", megabytes: 24, idleDays: 210, command: "npm ci"),
    ]

    /// The usual results, without their own projects, plus the folders above and one build folder.
    static var dependencyReport: ScanReport {
        let folders = dependencyFolders.map { folder in
            ScanFinding(
                category: .projectArtifacts, riskLevel: .review,
                reason: "Inactive project · " + ScanPolicy.projectDependencyRestoreNote(command: folder.command),
                path: "\(projectsRoot)/\(folder.project)/\(folder.name)", sizeBytes: folder.megabytes << 20,
                lastUsed: nil, confidence: 0.8
            )
        }
        let build = ScanFinding(
            category: .projectArtifacts, riskLevel: .safe, reason: "Build output", path: projectsRoot + "/atlas/target",
            sizeBytes: 1_480 << 20, lastUsed: nil, confidence: 0.9
        )
        return report(of: scanReport.findings.filter { $0.category != .projectArtifacts } + folders + [build])
    }

    static var dependencyOwners: OwnerInputs {
        OwnerInputs(
            homeDirectory: homeURL, installedApps: .empty, registeredRoots: [URL(fileURLWithPath: projectsRoot)],
            probe: FixtureProjectProbe(
                gitRoots: Set(dependencyFolders.map { "\(projectsRoot)/\($0.project)" }), markerRoots: []
            )
        )
    }

    /// `allRecent` puts every last edit an hour ago.
    static func dependencyActivity(allRecent: Bool = false) -> [String: ProjectActivityLabel] {
        let edited = dependencyFolders.compactMap { folder in
            folder.idleDays.map { days in
                ("\(projectsRoot)/\(folder.project)", Date().addingTimeInterval(allRecent ? -3_600 : -days * 86_400))
            }
        }
        return Dictionary(edited.map { ($0.0, ProjectActivityLabel(newestEditDate: $0.1)) }, uniquingKeysWith: { $1 })
    }
}
#endif
