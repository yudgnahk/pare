import XCTest
@testable import PareCore

/// The results screen shows at most four rows, folded per rule; the detail screen lists everything, grouped.
final class DiagnosticDigestTests: XCTestCase {

    private static let mb: Int64 = 1_000_000

    private static func size(_ megabytes: Int64, complete: Bool = true) -> String {
        ScanReportPresenter.formatFindingSize(bytes: megabytes * mb, isComplete: complete)
    }

    private static func finding(
        _ kind: DiagnosticKind, _ title: String, mb megabytes: Int64 = 0, path: String? = nil, complete: Bool = true,
        fact: String? = nil, secondLine: String? = nil, button: DiagnosticAction? = nil
    ) -> ScanFinding {
        let sizeFact = megabytes > 0 ? size(megabytes, complete: complete) : nil
        let brief = DiagnosticBrief(kind: kind, title: title, fact: fact ?? sizeFact, secondLine: secondLine)
        return ScanFinding(
            category: .diagnostics, riskLevel: .advanced, reason: "\(title) — do something about it",
            path: path ?? "/tmp/pare-digest/\(kind.rawValue)/\(title)", sizeBytes: megabytes * mb, lastUsed: nil, confidence: 0.9,
            annotations: [.explainOnly(action: "Do something about it")] + (button.map { [.noteAction($0)] } ?? []) + [.brief(brief)],
            isSizeComplete: complete
        )
    }

    private static func download(_ name: String, mb megabytes: Int64, complete: Bool = true) -> ScanFinding {
        finding(
            .partialDownloads, "Unfinished download", mb: megabytes, path: "/tmp/pare-digest/Downloads/\(name)",
            complete: complete, button: .revealInFinder(path: "/tmp/pare-digest/Downloads/\(name)")
        )
    }

    private static func holder(_ name: String, mb megabytes: Int64, pids: [Int32], system: Bool = false) -> ScanFinding {
        let identity = DeletedFilesHolder(command: name, displayName: name, pids: pids, isSystem: system)
        let brief = DiagnosticBrief(
            kind: .deletedOpenFiles, title: system ? "Restart your Mac to free space" : "Restart \(name) to free space",
            fact: size(megabytes)
        )
        return ScanFinding(
            category: .diagnostics, riskLevel: .advanced, reason: "\(size(megabytes)) held by deleted files — restart \(name) to reclaim it",
            path: "/private/var/folders/\(name)", sizeBytes: megabytes * mb, lastUsed: nil, confidence: 0.9,
            annotations: [.explainOnly(action: "Restart \(name)"), .deletedFilesHolder(identity)]
                + (system ? [] : [.noteAction(.showProcesses(pids: pids))]) + [.brief(brief)]
        )
    }

    private static let iCloud = finding(.iCloudStuckUploads, "iCloud is full, uploads stopped", fact: "29+ days", button: .openICloudStorage)
    private static let memory = finding(.memoryPressure, "Mac ran out of memory", fact: "3 times this week", button: .showProcesses(pids: []))
    private static let agent = finding(.launchdRestartLoop, "Launch agent keeps restarting", fact: "dev.example.daemon · 1,200 times")
    private static let docker = finding(.dockerMemory, "Docker can hold too much memory", fact: "up to 8 GB", button: .openDockerDesktop)

    func testNothingInNothingOut() {
        let cleanable = ScanFinding(
            category: .userCaches, riskLevel: .safe, reason: "A cache", path: "/tmp/pare-digest/cache", sizeBytes: 5 * Self.mb,
            lastUsed: nil, confidence: 0.9
        )

        for digest in [DiagnosticDigest.make(from: []), DiagnosticDigest.make(from: [cleanable])] {
            XCTAssertTrue(digest.isEmpty)
            XCTAssertTrue(digest.rows.isEmpty)
            XCTAssertTrue(digest.fixNow.isEmpty)
            XCTAssertTrue(digest.groups.isEmpty)
            XCTAssertNil(digest.showAllCount)
            XCTAssertNil(digest.yoursToRemoveFact)
            XCTAssertEqual(digest.itemCount, 0)
        }
    }

    func testOneProblemIsOneRowWithoutALink() throws {
        let browser = Self.finding(
            .browserOldVersions, "Reopen Chrome to finish its update", mb: 412,
            button: .openApp(bundleID: "com.google.Chrome", name: "Chrome")
        )

        let digest = DiagnosticDigest.make(from: [browser])

        let row = try XCTUnwrap(digest.rows.first)
        XCTAssertEqual(digest.rows.count, 1)
        XCTAssertNil(digest.showAllCount)
        XCTAssertEqual(row.title, "Reopen Chrome to finish its update")
        XCTAssertEqual(row.fact, Self.size(412))
        XCTAssertEqual(row.button, .openApp(bundleID: "com.google.Chrome", name: "Chrome"))
        XCTAssertEqual(row.secondLine, "Do something about it", "without a second line the explain-only action stands in")
        XCTAssertEqual(row.detail, browser.reason)
        XCTAssertEqual(row.tier, .fixNow)
        XCTAssertFalse(row.opensDetail)
        XCTAssertEqual(digest.fixNow, digest.rows)
    }

    func testFindingsOfOneRuleFoldIntoOneRowWithACount() throws {
        let downloads = [Self.download("a.crdownload", mb: 120), Self.download("b.part", mb: 520), Self.download("c.download", mb: 200)]

        let digest = DiagnosticDigest.make(from: downloads)

        let row = try XCTUnwrap(digest.rows.first)
        XCTAssertEqual(digest.rows.count, 1)
        XCTAssertEqual(row.title, "3 unfinished downloads")
        XCTAssertEqual(row.fact, Self.size(840))
        XCTAssertEqual(row.count, 3)
        XCTAssertEqual(row.button, .revealInFinder(path: "/tmp/pare-digest/Downloads/b.part"), "the largest one is revealed")
        XCTAssertEqual(digest.showAllCount, 3)
        XCTAssertEqual(digest.fixNow.map(\.title), ["Unfinished download", "Unfinished download", "Unfinished download"])
        XCTAssertEqual(digest.fixNow.map(\.fact), [Self.size(520), Self.size(200), Self.size(120)], "the detail screen keeps each one")
    }

    func testAPartialSizeInsideAFoldMakesTheTotalPartial() throws {
        let downloads = [Self.download("a.crdownload", mb: 120), Self.download("b.part", mb: 520, complete: false)]
        let single = DiagnosticDigest.make(from: [Self.download("b.part", mb: 520, complete: false)])
        let folded = DiagnosticDigest.make(from: downloads)

        XCTAssertEqual(single.rows.first?.fact, "≥ " + ScanReportPresenter.formatBytes(520 * Self.mb))
        XCTAssertEqual(folded.rows.first?.fact, "≥ " + ScanReportPresenter.formatBytes(640 * Self.mb))
        XCTAssertEqual(folded.rows.first?.isSizeComplete, false)
    }

    func testYoursToRemoveFoldsIntoOneRowWithItsTotal() throws {
        let findings = [
            Self.finding(.vmDiskImages, "Lima VM \"build\"", mb: 22_400, button: .copyCommand("limactl delete build")),
            Self.finding(.vmDiskImages, "Parallels VM \"Win 11\"", mb: 8_600),
            Self.finding(.largeFiles, "take1.mov", mb: 3_000),
            Self.finding(.largeFiles, "raw.mov", mb: 2_900, complete: false),
            Self.finding(.goToolchains, "1 older Go toolchain", mb: 1_300),
        ]

        let digest = DiagnosticDigest.make(from: findings)

        let row = try XCTUnwrap(digest.rows.first)
        XCTAssertEqual(digest.rows.count, 1)
        XCTAssertEqual(row.title, "5 large items only you can remove")
        XCTAssertEqual(row.fact, "≥ " + ScanReportPresenter.formatBytes(38_200 * Self.mb))
        XCTAssertTrue(row.opensDetail)
        XCTAssertNil(row.button)
        XCTAssertEqual(row.tier, .yoursToRemove)
        XCTAssertNil(digest.showAllCount, "only this row: its own button is the way in")
        XCTAssertTrue(digest.fixNow.isEmpty)
        XCTAssertEqual(digest.groups.map(\.title), ["Virtual machines", "Large files", "Go toolchains"])
        XCTAssertEqual(digest.groups.map(\.fact), [Self.size(31_000), "≥ " + ScanReportPresenter.formatBytes(5_900 * Self.mb), Self.size(1_300)])
        XCTAssertEqual(digest.groups.first?.rows.map(\.title), ["Lima VM \"build\"", "Parallels VM \"Win 11\""])
        XCTAssertEqual(digest.groups.first?.rows.first?.button, .copyCommand("limactl delete build"))
        XCTAssertEqual(digest.yoursToRemoveFact, row.fact)
        XCTAssertEqual(digest.itemCount, 5)
    }

    func testOneLargeItemReadsInTheSingular() {
        let digest = DiagnosticDigest.make(from: [Self.finding(.largeFiles, "take1.mov", mb: 3_000)])
        XCTAssertEqual(digest.rows.map(\.title), ["1 large item only you can remove"])
    }

    func testSizedRowsComeFirstBySizeThenUnsizedInTheFixedOrder() {
        let findings = [
            Self.docker, Self.agent, Self.memory, Self.iCloud,
            Self.finding(.swapUsage, "Swap is taking disk space", mb: 300),
            Self.finding(.largeFiles, "take1.mov", mb: 900),
            Self.finding(.tinyFileQueue, "Ledger has a stuck file queue", mb: 2_000),
        ]

        let digest = DiagnosticDigest.make(from: findings, maxRows: 10)

        XCTAssertEqual(digest.rows.map(\.title), [
            "Ledger has a stuck file queue", "1 large item only you can remove", "Swap is taking disk space",
            "iCloud is full, uploads stopped", "Mac ran out of memory", "Launch agent keeps restarting", "Docker can hold too much memory",
        ])
        XCTAssertEqual(digest.fixNow.map(\.title), [
            "Ledger has a stuck file queue", "Swap is taking disk space",
            "iCloud is full, uploads stopped", "Mac ran out of memory", "Launch agent keeps restarting", "Docker can hold too much memory",
        ])
        XCTAssertNil(digest.showAllCount, "seven items, seven rows: nothing is folded or cut")
    }

    func testCapOfFourKeepsASlotForYoursToRemove() {
        let findings = [
            Self.finding(.tinyFileQueue, "Ledger has a stuck file queue", mb: 2_000),
            Self.finding(.swapUsage, "Swap is taking disk space", mb: 900),
            Self.download("a.crdownload", mb: 800),
            Self.download("b.part", mb: 40),
            Self.finding(.browserOldVersions, "Reopen Chrome to finish its update", mb: 400),
            Self.finding(.largeFiles, "notes.sql", mb: 250),
            Self.finding(.staleDotFolders, "~/.oldtool", mb: 50),
            Self.iCloud,
        ]

        let digest = DiagnosticDigest.make(from: findings)

        XCTAssertEqual(digest.rows.map(\.title), [
            "Ledger has a stuck file queue", "Swap is taking disk space", "2 unfinished downloads", "2 large items only you can remove",
        ])
        XCTAssertEqual(digest.showAllCount, 8)
        XCTAssertEqual(digest.itemCount, 8)
        XCTAssertEqual(digest.fixNow.count, 6)
        XCTAssertEqual(DiagnosticDigest.make(from: findings, maxRows: 0).rows, [])
    }

    func testCutWithoutAFoldStillOffersShowAll() {
        let findings = [
            Self.iCloud, Self.memory, Self.agent, Self.docker, Self.finding(.swapUsage, "Swap is taking disk space", mb: 900),
        ]

        let digest = DiagnosticDigest.make(from: findings)

        XCTAssertEqual(digest.rows.count, 4)
        XCTAssertEqual(digest.rows.first?.title, "Swap is taking disk space")
        XCTAssertEqual(digest.rows.last?.title, "Launch agent keeps restarting")
        XCTAssertEqual(digest.showAllCount, 5)
    }

    func testDeletedFilesHoldersFoldAndLeaveMacOSToARestart() throws {
        let holders = [
            Self.holder("Ledger", mb: 500, pids: [30, 10]),
            Self.holder("linkd", mb: 210, pids: [1], system: true),
            Self.holder("Quill", mb: 400, pids: [20]),
        ]

        let digest = DiagnosticDigest.make(from: holders)

        let row = try XCTUnwrap(digest.rows.first)
        XCTAssertEqual(digest.rows.count, 1)
        XCTAssertEqual(digest.fixNow.count, 1, "holders are one row on the detail screen too")
        XCTAssertNil(digest.showAllCount)
        XCTAssertEqual(row.title, "Restart 2 apps to free space")
        XCTAssertEqual(row.fact, Self.size(900))
        XCTAssertEqual(row.secondLine, "Ledger, Quill hold deleted files. \(Self.size(210)) more needs a Mac restart.")
        XCTAssertEqual(row.button, .showProcesses(pids: [10, 20, 30]))
        XCTAssertEqual(row.count, 3)

        let oneApp = try XCTUnwrap(DiagnosticDigest.make(from: [holders[0]]).rows.first)
        XCTAssertEqual(oneApp.title, "Restart Ledger to free space")
        XCTAssertEqual(oneApp.secondLine, "Ledger holds deleted files.")

        let macOSOnly = try XCTUnwrap(DiagnosticDigest.make(from: [holders[1]]).rows.first)
        XCTAssertEqual(macOSOnly.title, "Restart your Mac to free space")
        XCTAssertEqual(macOSOnly.fact, Self.size(210))
        XCTAssertNil(macOSOnly.button)
    }

    func testAFindingWithoutABriefStillAppearsWithTodaysHeadline() throws {
        let plain = ScanFinding(
            category: .diagnostics, riskLevel: .advanced, reason: "Something odd was found. — look into it",
            path: "/tmp/pare-digest/odd", sizeBytes: 0, lastUsed: nil, confidence: 0.9,
            annotations: [.explainOnly(action: "Look into it"), .noteAction(.openLoginItems)]
        )
        let bare = ScanFinding(
            category: .diagnostics, riskLevel: .advanced, reason: "No annotations at all",
            path: "/tmp/pare-digest/bare", sizeBytes: 70 * Self.mb, lastUsed: nil, confidence: 0.9
        )

        let digest = DiagnosticDigest.make(from: [plain, bare, Self.docker])

        XCTAssertEqual(digest.rows.map(\.title), ["No annotations at all", "Docker can hold too much memory", "Something odd was found"])
        let row = try XCTUnwrap(digest.rows.last)
        XCTAssertNil(row.kind)
        XCTAssertNil(row.fact)
        XCTAssertEqual(row.secondLine, "Look into it")
        XCTAssertEqual(row.button, .openLoginItems)
        XCTAssertEqual(row.detail, plain.reason)
        XCTAssertEqual(digest.rows.first?.fact, Self.size(70))
        XCTAssertEqual(digest.fixNow.count, 3)
    }

    func testTiersComeFromTheKindAndCoverEveryRule() {
        let yours: Set<DiagnosticKind> = [
            .largeFiles, .oldDownloadArchives, .aiModelWeights, .staleDotFolders, .goToolchains, .npmDuplicateDependencies,
            .vmDiskImages, .androidEmulatorImages,
        ]

        XCTAssertEqual(DiagnosticKind.allCases.count, 17)
        for kind in DiagnosticKind.allCases {
            XCTAssertEqual(kind.tier, yours.contains(kind) ? .yoursToRemove : .fixNow, kind.rawValue)
            XCTAssertEqual(kind.groupTitle != nil, yours.contains(kind), kind.rawValue)
        }
        XCTAssertEqual(
            Array(DiagnosticKind.allCases.prefix(4)), [.iCloudStuckUploads, .memoryPressure, .launchdRestartLoop, .dockerMemory]
        )
    }

    func testOnlyPlainNamesGoIntoACommand() {
        for name in ["my vm", "it's", "say\"hi", "a;b", "$(id)", "`id`", "line\nbreak", "-rf", "", "a|b", "a&b", "a>b", "a*", "~x", "é"] {
            XCTAssertFalse(DiagnosticCommand.isShellSafe(name), name)
            XCTAssertNil(DiagnosticCommand.make("limactl delete", name: name), name)
        }
        XCTAssertEqual(DiagnosticCommand.make("limactl delete", name: "build-2.x_1"), "limactl delete build-2.x_1")
        XCTAssertNil(DiagnosticCommand.make("tool rm", name: "org/model"))
        XCTAssertEqual(DiagnosticCommand.make("tool rm", name: "org/model", allowingSlash: true), "tool rm org/model")
        XCTAssertNil(DiagnosticCommand.make("tool rm", name: "-org/model", allowingSlash: true))
    }
}
