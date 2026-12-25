import XCTest
import PareCore
@testable import PareApp

/// What the picks' bar says before, during and after a click, on screen and to VoiceOver.
@MainActor
final class ReviewPicksBarTests: XCTestCase {

    private static let home = "/nonexistent/pare-picks-bar/home"
    private static let code = home + "/Code"
    private static let mb: Int64 = 1_000_000
    private static let projects = ["atlas", "harbor", "pier", "quay", "reef", "dune"]

    private let atlasModules = code + "/atlas/node_modules"
    private let harborModules = code + "/harbor/node_modules"
    private let modules = ReviewPicks.kindId("node_modules")

    /// Free once labelled: atlas, harbor, pier. Held: quay (edited an hour ago), reef (no label).
    private func findings(harborIsPartial: Bool = false) -> [ScanFinding] {
        [
            finding(.review, atlasModules, 500),
            finding(.review, harborModules, 400, isSizeComplete: !harborIsPartial),
            finding(.review, Self.code + "/pier/.venv", 300),
            finding(.review, Self.code + "/quay/node_modules", 200),
            finding(.review, Self.code + "/reef/node_modules", 150),
            finding(.safe, Self.code + "/atlas/target", 600),
        ]
    }

    private func finding(
        _ risk: RiskLevel, _ path: String, _ megabytes: Int64, isSizeComplete: Bool = true
    ) -> ScanFinding {
        ScanFinding(
            category: .projectArtifacts, riskLevel: risk, reason: "test", path: path, sizeBytes: megabytes * Self.mb,
            lastUsed: nil, confidence: 1, isSizeComplete: isSizeComplete
        )
    }

    private func loaded(_ findings: [ScanFinding]) -> ScanDashboardViewModel {
        let vm = ScanDashboardViewModel()
        vm.applySnapshotResults(ScanReport(findings: findings, summaries: []), owners: OwnerInputs(
            homeDirectory: URL(fileURLWithPath: Self.home), installedApps: .empty,
            registeredRoots: [URL(fileURLWithPath: Self.code)],
            probe: SnapshotFixtures.FixtureProjectProbe(
                gitRoots: Set(Self.projects.map { Self.code + "/" + $0 }), markerRoots: []
            )
        ))
        let idleDays: [String: Double] = ["atlas": 100, "harbor": 40, "pier": 10, "quay": 0.04, "dune": 10]
        let labels = idleDays.map { project, days in
            (Self.code + "/" + project,
             ProjectActivityLabel(newestEditDate: Date().addingTimeInterval(-days * 86_400 - 60)))
        }
        vm.applyProjectActivity(Dictionary(uniqueKeysWithValues: labels), generation: vm.currentScanGeneration)
        return vm
    }

    private func bar(_ vm: ScanDashboardViewModel) throws -> ReviewPicksBarContent? {
        vm.reviewPicksBar(for: try XCTUnwrap(vm.cleanSections.first { $0.group == .projects }))
    }

    private func chip(_ id: String, in vm: ScanDashboardViewModel) throws -> ReviewPickChip {
        try XCTUnwrap(try bar(vm)?.chips.first { $0.id == id }, id)
    }

    private func labels(_ vm: ScanDashboardViewModel) throws -> [String] {
        try XCTUnwrap(try bar(vm)).chips.map { "\($0.isTicked ? "✓ " : "")\($0.pick.title) \($0.detail)" }
    }

    private func size(_ megabytes: Int64) -> String { ScanReportPresenter.formatBytes(megabytes * Self.mb) }

    // MARK: - Chips

    func testAChipSaysWhatAClickAddsThenThatItIsTicked() throws {
        let vm = loaded(findings())

        XCTAssertEqual(try labels(vm), [
            "All +3 · \(size(1_200))", "node_modules +2 · \(size(900))", ".venv +1 · \(size(300))",
            "Idle 30+ days +2 · \(size(900))", "Idle 90+ days +1 · \(size(500))",
        ])
        XCTAssertEqual(try bar(vm)?.note, "2 left out: edited recently or not checked")

        XCTAssertNotNil(vm.clickPick(try chip(modules, in: vm).pick))

        XCTAssertEqual(try labels(vm), [
            "All +1 · \(size(300))", "✓ node_modules 2", ".venv +1 · \(size(300))",
            "✓ Idle 30+ days 2", "✓ Idle 90+ days 1",
        ])
    }

    func testACutSizeIsALowerBoundUntilItsRowIsTicked() throws {
        let vm = loaded(findings(harborIsPartial: true))
        XCTAssertEqual(try chip(ReviewPicks.allId, in: vm).size, "≥ \(size(1_200))")
        XCTAssertEqual(try chip(ReviewPicks.kindId(".venv"), in: vm).size, size(300))

        vm.clickPickForTest(try chip(modules, in: vm).pick)

        XCTAssertEqual(try chip(ReviewPicks.allId, in: vm).size, size(300))
    }

    /// A ticked chip counts what its click takes away, so never a held member the user ticked.
    func testATickedChipCountsNoHeldMember() throws {
        let held = Self.code + "/dune/node_modules/a.bin"
        let vm = loaded(findings() + [finding(.review, held, 60), finding(.review, Self.code + "/dune/node_modules/b.bin", 70)])
        vm.applyCacheActivity(
            [held: CacheActivityLabel(activity: .hot, newestEntryDate: Date())], generation: vm.currentScanGeneration
        )
        vm.clickPickForTest(try chip(ReviewPicks.allId, in: vm).pick)
        vm.toggleSelection(path: held)
        XCTAssertTrue(vm.isSelected(path: held))

        let all = try chip(ReviewPicks.allId, in: vm)

        XCTAssertTrue(all.isTicked)
        XCTAssertEqual(all.count, 4)
        XCTAssertEqual(vm.togglePick(all.pick)?.count, -4)
        XCTAssertTrue(vm.isSelected(path: held))
    }

    // MARK: - No chips

    func testWhileLabelsArePendingThereIsOneLineAndNoChip() throws {
        let vm = loaded(findings())
        let all = try chip(ReviewPicks.allId, in: vm)

        vm.applySnapshotLabelingCacheActivity()

        XCTAssertEqual(try bar(vm), ReviewPicksBarContent(chips: [], note: "Checking recent activity…"))
        XCTAssertNil(vm.clickPick(all.pick))
    }

    func testAllHeldIsOneLineAndNoChip() throws {
        let vm = loaded(findings())
        vm.applyProjectActivity([:], generation: vm.currentScanGeneration)

        XCTAssertEqual(
            try bar(vm), ReviewPicksBarContent(chips: [], note: "All 5 dependency folders are recent or unchecked. Tick them one by one.")
        )
    }

    func testNoBarWithoutDependencyFoldersOrDuringARescan() throws {
        let builds = loaded([finding(.safe, Self.code + "/atlas/target", 600), finding(.review, Self.code + "/atlas/dist", 90)])
        XCTAssertNil(try bar(builds))
        builds.applySnapshotLabelingCacheActivity()
        XCTAssertNil(try bar(builds), "nothing to wait for")

        let scanning = loaded(findings())
        scanning.applySnapshotScanning(step: 1, completed: 1, total: 36, title: "Caches…")
        XCTAssertNil(try bar(scanning))
    }

    // MARK: - VoiceOver

    func testVoiceOverNamesTheClickAndTheTooltipTheSet() throws {
        let vm = loaded(findings())
        XCTAssertEqual(ScanDashboardViewModel.picksLabel, "Add dependencies")
        XCTAssertEqual(try bar(vm)?.chips.map(\.accessibilityLabel), [
            "Add all dependencies, 3 folders, \(size(1_200)), to the selection",
            "Add 2 node_modules folders, \(size(900)), to the selection",
            "Add 1 .venv folder, \(size(300)), to the selection",
            "Add 2 folders idle for 30 days or more, \(size(900)), to the selection",
            "Add 1 folder idle for 90 days or more, \(size(500)), to the selection",
        ])
        XCTAssertEqual(try bar(vm)?.chips.map(\.help), [
            "All dependencies", "node_modules folders", ".venv folders", "Projects with no edit in 30 days or more",
            "Projects with no edit in 90 days or more",
        ])

        vm.clickPickForTest(try chip(modules, in: vm).pick)

        XCTAssertEqual(
            try chip(modules, in: vm).accessibilityLabel, "Remove 2 node_modules folders from the selection"
        )
    }

    func testAClickAnnouncesTheMoveAndTheNewSelection() throws {
        let vm = loaded(findings())
        XCTAssertEqual(vm.selectedCandidatesCount, 1)

        let added = vm.clickPick(try chip(modules, in: vm).pick)
        let removed = vm.clickPick(try chip(modules, in: vm).pick)

        XCTAssertEqual(added, "2 added. 3 selected, \(size(1_500)).")
        XCTAssertEqual(removed, "2 removed. 1 selected, \(size(600)).")
        XCTAssertEqual(
            ScanDashboardViewModel.pickAnnouncement(.init(count: -2, bytes: -5), selectedCount: 0, selectedBytes: 0),
            "2 removed. Nothing selected."
        )
    }
}

private extension ScanDashboardViewModel {
    func clickPickForTest(_ pick: ReviewPick, line: UInt = #line) {
        XCTAssertNotNil(clickPick(pick), line: line)
    }
}
