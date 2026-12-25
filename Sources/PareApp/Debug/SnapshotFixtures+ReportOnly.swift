#if DEBUG
import Foundation
import PareCore

extension SnapshotFixtures {
    /// The canned scan with a database dump in one build folder, so the scan holds that folder back.
    static var heldFolderReport: ScanReport {
        let build = homeURL.path + "/Code/blog/target"
        let note = ReportOnlyNote(name: "dump.sql", isFile: true)
        let held = ScanFinding(
            category: .projectArtifacts, riskLevel: .advanced, reason: "Build output. \(note.text)", path: build,
            sizeBytes: 2_160_000_000, lastUsed: nil, confidence: 0.9, annotations: [.holdsReportOnly(note)]
        )
        let dump = ScanFinding(
            category: .diagnostics, riskLevel: .advanced, reason: "Large file", path: build + "/db/" + note.name,
            sizeBytes: 1_300_000_000, lastUsed: nil, confidence: 0.9,
            annotations: [.brief(DiagnosticBrief(kind: .largeFiles, title: note.name, fact: "1.3 GB · 96 days", tag: "Database dump"))]
        )
        return report(of: scanReport.findings.filter { $0.path != build } + [held, dump])
    }
}
#endif
