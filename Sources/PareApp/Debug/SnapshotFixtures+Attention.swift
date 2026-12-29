#if DEBUG
import Foundation
import PareCore

private enum Unit {
    static let gb: Int64 = 1_000_000_000
    static let mb: Int64 = 1_000_000
    static let home = SnapshotFixtures.root + "/home"
}

/// Diagnostics as the rules emit them, for the "Needs your attention" scenes.
extension SnapshotFixtures {
    /// Every `Open <name>` button counts as installed, so pictures do not depend on this Mac.
    static func attention(_ findings: [ScanFinding]) -> AttentionContent {
        AttentionContent.make(from: findings, isInstalled: { _ in true })
    }

    /// The worst case: four results rows, a fold, a cut and five groups.
    static var attentionFindings: [ScanFinding] {
        holders + downloads + [iCloudUploads, memoryPressure, launchAgent] + yoursToRemove
    }

    static var attentionOneProblem: [ScanFinding] {
        [note(
            "Google Chrome still holds version 141.0.7390.55", action: "Quit and reopen Google Chrome to finish its update",
            path: Unit.home + "/Library/Application Support/Google/Chrome/Versions/141.0.7390.55", bytes: 412 * Unit.mb,
            brief: DiagnosticBrief(
                kind: .browserOldVersions, title: "Reopen Google Chrome to finish its update",
                fact: DiagnosticBrief.sizeFact(bytes: 412 * Unit.mb)
            ),
            button: .openApp(bundleID: "com.google.Chrome", name: "Google Chrome")
        )]
    }

    static var attentionYoursOnly: [ScanFinding] { yoursToRemove }

    /// The scan report of the results scenes with these diagnostics in place of the usual two.
    static func scanReport(attention findings: [ScanFinding]) -> ScanReport {
        report(of: scanReport.findings.filter { $0.category != .diagnostics } + findings)
    }

    private static var holders: [ScanFinding] {
        [("Ledger", 520, false), ("Quill", 310, false), ("node", 180, false), ("Tern", 90, false), ("linkd", 210, true)]
            .enumerated().map { index, entry in
                ScanFinding(
                    category: .diagnostics, riskLevel: .advanced,
                    reason: "\(entry.0) holds \(entry.1) MB of deleted files — restart \(entry.0) to reclaim it",
                    path: root + "/deleted-open-files/\(entry.0)", sizeBytes: Int64(entry.1) * Unit.mb, lastUsed: nil, confidence: 1,
                    annotations: [
                        .explainOnly(action: "Restart \(entry.0)"),
                        .deletedFilesHolder(DeletedFilesHolder(
                            command: entry.0, displayName: entry.0, pids: [Int32(400 + index)], isSystem: entry.2
                        )),
                    ]
                )
            }
    }

    private static var downloads: [ScanFinding] {
        [("atlas-export.zip.crdownload", 520, 9), ("field-notes.mov.download", 210, 4), ("harbor-setup.dmg.part", 110, 31)]
            .enumerated().map { index, entry in
                let more = index == 2 ? " (+2 more)" : ""
                return note(
                    "\"\(entry.0)\" stopped \(entry.2) days ago\(more)",
                    action: "Resume or remove it in your browser's downloads list",
                    path: Unit.home + "/Downloads/\(entry.0)", bytes: Int64(entry.1) * Unit.mb,
                    brief: DiagnosticBrief(
                        kind: .partialDownloads, title: "Unfinished download",
                        fact: DiagnosticBrief.sizeFact(bytes: Int64(entry.1) * Unit.mb, then: DiagnosticBrief.days(entry.2)),
                        tag: entry.0
                    ),
                    button: .revealInFinder(path: Unit.home + "/Downloads/\(entry.0)")
                )
            }
    }

    private static let iCloudUploads = note(
        "Documents isn't backed up to iCloud for 29+ days", action: "Free up iCloud storage",
        path: Unit.home + "/Library/Mobile Documents", bytes: 0,
        brief: DiagnosticBrief(
            kind: .iCloudStuckUploads, title: "iCloud is full, uploads stopped", fact: "29+ days",
            secondLine: "Documents: 2.1 GB (340 items) waiting. Or turn off Desktop & Documents in iCloud Drive."
        ),
        button: .openICloudStorage
    )

    private static let memoryPressure = note(
        "Ran out of memory on Dec 21, 2026; largest process was Quill (6.2 GB). 3 memory shortages in the last 7 days.",
        action: "Quit memory-heavy apps such as Quill", path: root + "/Library/Logs/DiagnosticReports/JetsamEvent", bytes: 0,
        brief: DiagnosticBrief(kind: .memoryPressure, title: "Mac ran out of memory", fact: "3 times this week"),
        button: .showProcesses(pids: [])
    )

    private static let launchAgent = note(
        "dev.example.syncd restarted 1,240 times; last exit code 78",
        action: "Check or remove dev.example.syncd.plist in ~/Library/LaunchAgents",
        path: Unit.home + "/Library/LaunchAgents/dev.example.syncd.plist", bytes: 0,
        brief: DiagnosticBrief(
            kind: .launchdRestartLoop, title: "Launch agent keeps restarting", fact: "dev.example.syncd · 1,240 times"
        ),
        button: .revealInFinder(path: Unit.home + "/Library/LaunchAgents/dev.example.syncd.plist")
    )

    private static var yoursToRemove: [ScanFinding] {
        [
            item(
                .vmDiskImages, "Lima VM \"build\"", gb: 22.4, path: "/.lima/build/diffdisk",
                action: "Run `limactl delete build` if you no longer need it", button: .copyCommand("limactl delete build")
            ),
            item(
                .vmDiskImages, "Parallels VM \"Win 11\"", gb: 8.6, path: "/Parallels/Win 11.pvm",
                action: "Delete it in Parallels Desktop if you no longer need it",
                button: .openApp(bundleID: "com.parallels.desktop.console", name: "Parallels Desktop")
            ),
            item(
                .largeFiles, "tidepool-raw-footage.mov", gb: 3.1, days: 212, path: "/Movies/tidepool-raw-footage.mov",
                action: "Move it to external storage if you don't need it here",
                button: .revealInFinder(path: Unit.home + "/Movies/tidepool-raw-footage.mov")
            ),
            item(
                .largeFiles, "ledger-2025.sql", gb: 1.6, days: 96, path: "/Documents/ledger-2025.sql", tag: "Database dump",
                action: "Delete the dump in Finder once you no longer need to restore it",
                button: .revealInFinder(path: Unit.home + "/Documents/ledger-2025.sql")
            ),
            item(
                .largeFiles, "atlas-survey-results-final-export-with-attachments.tar", gb: 1.2, days: 41,
                path: "/Desktop/atlas-survey.tar", action: "Move it to external storage if you don't need it here",
                button: .revealInFinder(path: Unit.home + "/Desktop/atlas-survey.tar"), isComplete: false
            ),
            item(
                .goToolchains, "2 older Go toolchains", gb: 1.3, path: "/go/pkg/mod/golang.org",
                action: "`go clean -modcache` removes them with all cached modules",
                secondLine: "Also removes every cached module.", button: .copyCommand("go clean -modcache")
            ),
            item(
                .aiModelWeights, "Ollama models", gb: 9.4, path: "/.ollama/models",
                action: "Remove models you no longer use with `ollama rm <model>`",
                secondLine: "Then `ollama rm` the ones you don't use.", button: .copyCommand("ollama list")
            ),
            item(
                .vmDiskImages, "Colima container data", gb: 4.2, path: "/.colima/_lima/_disks/colima/datadisk",
                action: "Holds Colima's containers and volumes; remove them with Colima, never in Finder",
                secondLine: "Remove containers with Colima, never in Finder.", button: nil
            ),
        ]
    }

    private static func item(
        _ kind: DiagnosticKind, _ title: String, gb gigabytes: Double, days: Int? = nil, path: String, tag: String? = nil,
        action: String, secondLine: String? = nil, button: DiagnosticAction?, isComplete: Bool = true
    ) -> ScanFinding {
        let bytes = Int64(gigabytes * Double(Unit.gb))
        return note(
            "\(title)\(days.map { " untouched for \($0) days" } ?? "")", action: action, path: Unit.home + path, bytes: bytes,
            brief: DiagnosticBrief(
                kind: kind, title: title,
                fact: DiagnosticBrief.sizeFact(bytes: bytes, isComplete: isComplete, then: days.map(DiagnosticBrief.days)),
                secondLine: secondLine, tag: tag
            ),
            button: button, isComplete: isComplete
        )
    }

    private static func note(
        _ headline: String, action: String, path: String, bytes: Int64, brief: DiagnosticBrief,
        button: DiagnosticAction?, isComplete: Bool = true
    ) -> ScanFinding {
        ScanFinding(
            category: .diagnostics, riskLevel: .advanced, reason: "\(headline) — \(action)", path: path,
            sizeBytes: bytes, lastUsed: nil, confidence: 1,
            annotations: [.explainOnly(action: action)] + (button.map { [.noteAction($0)] } ?? []) + [.brief(brief)],
            isSizeComplete: isComplete
        )
    }
}
#endif
