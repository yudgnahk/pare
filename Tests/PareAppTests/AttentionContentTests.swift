import XCTest
import PareCore
@testable import PareApp

/// "Needs your attention" is drawn from the digest of the shown scan; a newer scan replaces it.
@MainActor
final class AttentionContentTests: XCTestCase {

    private static let root = "/nonexistent/pare-attention"
    private static let mb: Int64 = 1_000_000
    private static let vmApp = "com.example.vm"

    private func finding(
        _ kind: DiagnosticKind, _ title: String, mb megabytes: Int64 = 0, headline: String? = nil,
        action: String = "Do something about it", secondLine: String? = nil, button: DiagnosticAction? = nil
    ) -> ScanFinding {
        let brief = DiagnosticBrief(
            kind: kind, title: title, fact: megabytes > 0 ? DiagnosticBrief.sizeFact(bytes: megabytes * Self.mb) : nil,
            secondLine: secondLine
        )
        return ScanFinding(
            category: .diagnostics, riskLevel: .advanced, reason: "\(headline ?? title) — \(action)",
            path: "\(Self.root)/\(kind.rawValue)/\(title)", sizeBytes: megabytes * Self.mb, lastUsed: nil, confidence: 0.9,
            annotations: [.explainOnly(action: action)] + (button.map { [.noteAction($0)] } ?? []) + [.brief(brief)]
        )
    }

    private var vmDisk: ScanFinding {
        finding(
            .vmDiskImages, "Example VM \"build\"", mb: 9_000,
            button: .openApp(bundleID: Self.vmApp, name: "Example")
        )
    }

    private var limaDisk: ScanFinding {
        finding(.vmDiskImages, "Lima VM \"build\"", mb: 4_000, button: .copyCommand("limactl delete build"))
    }

    private var largeFile: ScanFinding {
        finding(.largeFiles, "tidepool.mov", mb: 2_000, button: .revealInFinder(path: Self.root + "/tidepool.mov"))
    }

    private var iCloud: ScanFinding {
        finding(.iCloudStuckUploads, "iCloud is full, uploads stopped", button: .openICloudStorage)
    }

    private func report(_ findings: [ScanFinding]) -> ScanReport { ScanReport(findings: findings, summaries: []) }

    // MARK: - Open <name>

    func testOpenAppIsHiddenWhenTheAppIsNotInstalled() throws {
        let content = AttentionContent.make(from: [vmDisk, limaDisk], isInstalled: { _ in false })
        let rows = try XCTUnwrap(content.digest.groups.first).rows

        XCTAssertEqual(content.missingApps, [Self.vmApp])
        XCTAssertEqual(rows.map(\.title), ["Example VM \"build\"", "Lima VM \"build\""], "the row itself stays")
        XCTAssertNil(content.button(for: rows[0]))
        XCTAssertEqual(content.button(for: rows[1]), .copyCommand("limactl delete build"), "other buttons are untouched")
    }

    func testOpenAppIsOfferedWhenTheAppIsInstalled() throws {
        let content = AttentionContent.make(from: [vmDisk], isInstalled: { $0 == Self.vmApp })
        let row = try XCTUnwrap(content.digest.groups.first?.rows.first)

        XCTAssertTrue(content.missingApps.isEmpty)
        XCTAssertEqual(content.button(for: row), .openApp(bundleID: Self.vmApp, name: "Example"))
    }

    func testEachAppIsLookedUpOncePerScanAndNeverForADraw() throws {
        var lookups: [String] = []
        let vm = ScanDashboardViewModel()
        vm.isAppInstalled = { lookups.append($0); return true }

        vm.applySnapshotResults(report([vmDisk, limaDisk, iCloud]), owners: SnapshotFixtures.ownerInputs)
        XCTAssertEqual(lookups, [Self.vmApp])

        let row = try XCTUnwrap(vm.attention.digest.groups.first?.rows.first)
        _ = vm.attention.button(for: row)
        _ = vm.attention.button(for: row)
        XCTAssertEqual(lookups, [Self.vmApp], "reading a button asks nothing")
    }

    // MARK: - A newer scan

    func testANewerScanRebuildsTheContent() {
        let vm = ScanDashboardViewModel()
        vm.isAppInstalled = { _ in true }
        XCTAssertTrue(vm.attention.digest.isEmpty)

        vm.applySnapshotResults(report([vmDisk, limaDisk, largeFile, iCloud]), owners: SnapshotFixtures.ownerInputs)
        XCTAssertEqual(vm.attention.digest.itemCount, 4)
        XCTAssertEqual(vm.attention.facts, "4 items · Pare changes nothing here")
        XCTAssertEqual(vm.attention.digest.groups.map(\.kind), [.vmDiskImages, .largeFiles])

        vm.applySnapshotResults(report([largeFile]), owners: SnapshotFixtures.ownerInputs)
        XCTAssertEqual(vm.attention.digest.itemCount, 1)
        XCTAssertEqual(vm.attention.facts, "1 item · Pare changes nothing here")
        XCTAssertEqual(vm.attention.digest.groups.map(\.kind), [.largeFiles])
        XCTAssertTrue(vm.attention.digest.fixNow.isEmpty)
    }

    func testANewerScanWithNothingLeavesTheEmptyState() {
        let vm = ScanDashboardViewModel()
        vm.applySnapshotResults(report([iCloud]), owners: SnapshotFixtures.ownerInputs)
        XCTAssertFalse(vm.attention.digest.isEmpty)

        vm.applySnapshotResults(report([]), owners: SnapshotFixtures.ownerInputs)

        XCTAssertTrue(vm.attention.digest.isEmpty)
        XCTAssertEqual(vm.attention.digest.itemCount, 0)
        XCTAssertNil(vm.attention.facts, "the empty page has no count line")
        XCTAssertEqual(vm.attention, .empty)
        XCTAssertEqual(AttentionDetailScreen.emptyText, "Nothing needs attention.")
    }

    func testTheLargestGroupStartsOpenAndAChoiceSurvivesWhileItsGroupDoes() {
        let first = AttentionContent.make(from: [vmDisk, largeFile], isInstalled: { _ in true })
        XCTAssertEqual(first.openGroupIDs(chosen: nil), [DiagnosticKind.vmDiskImages.rawValue])
        XCTAssertEqual(first.openGroupIDs(chosen: []), [], "closing every group is a choice")
        XCTAssertEqual(
            first.openGroupIDs(chosen: [DiagnosticKind.largeFiles.rawValue]), [DiagnosticKind.largeFiles.rawValue]
        )

        let newer = AttentionContent.make(from: [vmDisk], isInstalled: { _ in true })
        XCTAssertEqual(
            newer.openGroupIDs(chosen: [DiagnosticKind.largeFiles.rawValue]), [DiagnosticKind.vmDiskImages.rawValue],
            "the chosen group is gone, so the largest opens"
        )
        XCTAssertEqual(AttentionContent.empty.openGroupIDs(chosen: nil), [])
    }

    // MARK: - Nothing is lost in the short row

    func testTooltipKeepsTheCutListAndTheAdvice() throws {
        let cut = finding(
            .memoryPressure, "Mac ran out of memory", headline: "Ran out of memory twice (+3 more)",
            action: "Quit memory-heavy apps", secondLine: "Low disk makes it worse."
        )
        let row = try XCTUnwrap(AttentionContent.make(from: [cut], isInstalled: { _ in true }).digest.rows.first)
        let tooltip = AttentionContent.tooltip(for: row)

        XCTAssertTrue(tooltip.contains("(+3 more)"), tooltip)
        XCTAssertTrue(tooltip.contains("Quit memory-heavy apps"), tooltip)
        XCTAssertTrue(tooltip.contains("Low disk makes it worse."), tooltip)
    }

    func testTooltipDoesNotRepeatAdviceTheReasonAlreadyHolds() throws {
        let row = try XCTUnwrap(AttentionContent.make(from: [iCloud], isInstalled: { _ in true }).digest.rows.first)

        XCTAssertEqual(AttentionContent.tooltip(for: row), "iCloud is full, uploads stopped — Do something about it")
    }

    func testAFindingWithoutABriefStillAppears() throws {
        let plain = ScanFinding(
            category: .diagnostics, riskLevel: .advanced, reason: "Something is odd — look at it",
            path: Self.root + "/odd", sizeBytes: 0, lastUsed: nil, confidence: 0.9,
            annotations: [.explainOnly(action: "Look at it")]
        )
        let content = AttentionContent.make(from: [plain], isInstalled: { _ in true })
        let row = try XCTUnwrap(content.digest.rows.first)

        XCTAssertEqual(row.title, "Something is odd")
        XCTAssertEqual(content.digest.fixNow.map(\.title), ["Something is odd"])
        XCTAssertEqual(content.facts, "1 item · Pare changes nothing here")
    }

    func testTheCommandIsShownAndSpokenAsItIsCopied() throws {
        let content = AttentionContent.make(from: [limaDisk], isInstalled: { _ in true })
        let row = try XCTUnwrap(content.digest.groups.first?.rows.first)

        XCTAssertEqual(AttentionContent.command(of: row), "limactl delete build")
        XCTAssertNil(AttentionContent.command(of: try XCTUnwrap(content.digest.rows.first)), "the folded row copies nothing")
        XCTAssertEqual(
            AttentionContent.spokenLabel(for: row), "Lima VM \"build\", \(DiagnosticBrief.sizeFact(bytes: 4_000 * Self.mb))"
        )
    }

    func testTheCommandHasItsOwnLineOnlyWhenTheAdviceDoesNotSpellItOut() throws {
        func row(action: String) throws -> DiagnosticDigest.Row {
            let disk = finding(
                .vmDiskImages, "Lima VM \"build\"", mb: 4_000, action: action, button: .copyCommand("limactl delete build")
            )
            return try XCTUnwrap(AttentionContent.make(from: [disk], isInstalled: { _ in true }).digest.groups.first?.rows.first)
        }
        XCTAssertNil(AttentionContent.commandLine(of: try row(action: "Run `limactl delete build` if you no longer need it")))
        XCTAssertEqual(AttentionContent.commandLine(of: try row(action: "Remove what you don't use")), "limactl delete build")
    }

    func testShowAllIsNamedForVoiceOverOnlyWhenTheDigestCounts() {
        let many = AttentionContent.make(from: [iCloud, vmDisk, largeFile], isInstalled: { _ in true })
        XCTAssertEqual(many.digest.showAllCount, 3)
        XCTAssertEqual(many.showAllLabel, "Show all 3 items needing attention")

        let yoursOnly = AttentionContent.make(from: [vmDisk, largeFile], isInstalled: { _ in true })
        XCTAssertNil(yoursOnly.showAllLabel, "its own Show button is the way in")
        XCTAssertEqual(yoursOnly.digest.rows.map(\.opensDetail), [true])
    }

    // MARK: - Copied

    func testCopyFeedbackNamesTheRowAnnouncesAndClears() async throws {
        var announced: [String] = []
        let feedback = AttentionCopyFeedback(seconds: 0.05, announce: { announced.append($0) })

        feedback.show(rowID: "a")
        XCTAssertEqual(feedback.copiedRowID, "a")
        XCTAssertEqual(announced, ["Command copied"])

        for _ in 0..<200 where feedback.copiedRowID != nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertNil(feedback.copiedRowID)
        XCTAssertEqual(AttentionCopyFeedback.shownSeconds, 2)
    }
}
