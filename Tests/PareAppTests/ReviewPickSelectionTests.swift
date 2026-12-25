import XCTest
import PareCore
@testable import PareApp

/// Review picks tick dependency folders of idle projects in one click and never a held, hidden or uncleanable row.
@MainActor
final class ReviewPickSelectionTests: XCTestCase {

    private static let home = "/nonexistent/pare-pick/home"
    private static let code = home + "/Code"
    private static let mb: Int64 = 1_000_000
    private static let projects = ["atlas", "harbor", "pier", "quay", "reef", "lagoon", "vault", "cove", "dune"]

    private let atlasModules = code + "/atlas/node_modules"
    private let harborModules = code + "/harbor/node_modules"
    private let pierVenv = code + "/pier/.venv"
    private let quayModules = code + "/quay/node_modules"
    private let reefModules = code + "/reef/node_modules"
    private let lagoonModules = code + "/lagoon/node_modules"
    private let atlasTarget = code + "/atlas/target"
    private let atlasDist = code + "/atlas/dist"
    private let vaultModules = code + "/vault/node_modules"
    private let npm = home + "/.npm/_cacache/a"
    private let swap = "/private/var/vm"

    /// Free rows: atlas, harbor, pier, lagoon. Held once labelled: quay (edited an hour ago), reef (no label).
    private var findings: [ScanFinding] {
        [
            finding(.review, atlasModules, 500),
            finding(.review, harborModules, 400),
            finding(.review, pierVenv, 300),
            finding(.review, quayModules, 200),
            finding(.review, reefModules, 150),
            finding(.review, lagoonModules, 20),
            finding(.safe, atlasTarget, 600),
            finding(.review, atlasDist, 250),
            finding(.advanced, vaultModules, 700),
            finding(.safe, npm, 200, category: .developerPackageCaches),
            ScanFinding(
                category: .diagnostics, riskLevel: .advanced, reason: "swap", path: swap, sizeBytes: 999 * Self.mb,
                lastUsed: nil, confidence: 1, annotations: [.explainOnly(action: "Restart")]
            ),
        ]
    }

    private var labels: [String: ProjectActivityLabel] {
        [
            root("atlas"): ago(days: 100), root("harbor"): ago(days: 40), root("pier"): ago(days: 10),
            root("lagoon"): ago(days: 200), root("quay"): ago(days: 0.04), root("vault"): ago(days: 100),
            root("cove"): ago(days: 100), root("dune"): ago(days: 100),
        ]
    }

    private var freePaths: Set<String> { [atlasModules, harborModules, pierVenv, lagoonModules] }

    private func root(_ project: String) -> String { "\(Self.code)/\(project)" }

    private func ago(days: Double) -> ProjectActivityLabel {
        ProjectActivityLabel(newestEditDate: Date().addingTimeInterval(-days * 86_400 - 60))
    }

    private func finding(
        _ risk: RiskLevel, _ path: String, _ megabytes: Int64, category: ScanCategory = .projectArtifacts,
        annotations: [FindingAnnotation] = []
    ) -> ScanFinding {
        ScanFinding(
            category: category, riskLevel: risk, reason: "test", path: path, sizeBytes: megabytes * Self.mb,
            lastUsed: nil, confidence: 1, annotations: annotations
        )
    }

    /// Results as they are before any label landed.
    private func unlabelled(
        _ findings: [ScanFinding], projects: [String] = ReviewPickSelectionTests.projects
    ) -> ScanDashboardViewModel {
        let vm = ScanDashboardViewModel(
            growthStore: GrowthSnapshotStore(
                directory: FileManager.default.temporaryDirectory.appendingPathComponent("pare-pick-\(UUID().uuidString)")
            ),
            cacheActivityLabeler: { _ in [:] },
            projectActivityLabeler: { _ in [:] }
        )
        let inputs = OwnerInputs(
            homeDirectory: URL(fileURLWithPath: Self.home),
            installedApps: .empty,
            registeredRoots: [URL(fileURLWithPath: Self.code)],
            probe: SnapshotFixtures.FixtureProjectProbe(gitRoots: Set(projects.map { root($0) }), markerRoots: [])
        )
        vm.applySnapshotResults(ScanReport(findings: findings, summaries: []), owners: inputs)
        return vm
    }

    private func loaded(extra: [ScanFinding] = []) -> ScanDashboardViewModel {
        let vm = unlabelled(findings + extra)
        vm.applyProjectActivity(labels, generation: vm.currentScanGeneration)
        return vm
    }

    private func picks(_ vm: ScanDashboardViewModel) throws -> [ReviewPick] {
        vm.reviewPicks(for: try section(vm))
    }

    private func section(_ vm: ScanDashboardViewModel) throws -> CleanSection {
        try XCTUnwrap(vm.cleanSections.first { $0.group == .projects }, "Projects")
    }

    private func pick(_ id: String, in vm: ScanDashboardViewModel) throws -> ReviewPick {
        try XCTUnwrap(try picks(vm).first { $0.id == id }, id)
    }

    private func row(_ path: String, in vm: ScanDashboardViewModel) throws -> CleanRow {
        try XCTUnwrap(vm.cleanRows.first { $0.record.folderPath == path && $0.isSelectable }, path)
    }

    private func ids(_ paths: Set<String>, in vm: ScanDashboardViewModel) throws -> Set<String> {
        Set(try paths.map { try row($0, in: vm).id })
    }

    private func tickByHand(_ path: String, in vm: ScanDashboardViewModel) throws {
        vm.toggleFolder(ScanDashboardViewModel.folderRow(try row(path, in: vm)))
    }

    /// Clicks each pick that still has something to add; a ticked one would remove its rows.
    private func addEveryPick(in vm: ScanDashboardViewModel) throws {
        for id in try picks(vm).map(\.id) {
            let found = try pick(id, in: vm)
            if !vm.isPickTicked(found) { vm.togglePick(found) }
        }
    }

    private func cleanSet(_ vm: ScanDashboardViewModel) throws -> Set<String> {
        Set(try XCTUnwrap(vm.findingsToClean(for: .selected)).map(\.path))
    }

    private func markHot(_ paths: [String], in vm: ScanDashboardViewModel) {
        let hot = CacheActivityLabel(activity: .hot, newestEntryDate: Date())
        vm.applyCacheActivity(
            Dictionary(uniqueKeysWithValues: paths.map { ($0, hot) }), generation: vm.currentScanGeneration
        )
    }

    // MARK: - Which rows

    func testPicksNameOnlyFreeReviewDependencyFolders() throws {
        let vm = loaded()

        let found = try picks(vm)

        XCTAssertEqual(found.map(\.title), ["All", "node_modules", ".venv", "Idle 30+ days", "Idle 90+ days"])
        XCTAssertEqual(found.first?.folderIds, try ids(freePaths, in: vm))
        XCTAssertEqual(
            try pick(ReviewPicks.kindId("node_modules"), in: vm).folderIds,
            try ids([atlasModules, harborModules, lagoonModules], in: vm)
        )
        XCTAssertEqual(try pick(ReviewPicks.kindId(".venv"), in: vm).folderIds, try ids([pierVenv], in: vm))
        XCTAssertEqual(
            try pick(ReviewPicks.idleId(days: 30), in: vm).folderIds,
            try ids([atlasModules, harborModules, lagoonModules], in: vm)
        )
        XCTAssertEqual(
            try pick(ReviewPicks.idleId(days: 90), in: vm).folderIds, try ids([atlasModules, lagoonModules], in: vm)
        )
    }

    func testEveryPickTogetherTicksNoHeldSafeOtherReviewOrUncleanableRow() throws {
        let vm = loaded()
        let before = try cleanSet(vm)
        XCTAssertEqual(before, [atlasTarget, npm])

        try addEveryPick(in: vm)

        XCTAssertEqual(try cleanSet(vm), before.union(freePaths))
        for path in [quayModules, reefModules, atlasDist, vaultModules, swap] {
            XCTAssertFalse(vm.isSelected(path: path), path)
        }
    }

    func testOtherSectionsHaveNoPicks() throws {
        let vm = loaded()

        for other in vm.cleanSections where other.group != .projects {
            XCTAssertEqual(vm.reviewPicks(for: other), [], "\(other.group)")
            XCTAssertNil(vm.leftOutText(for: other), "\(other.group)")
        }
    }

    func testFoldedAndCappedRowsJoin() throws {
        let names = (0..<130).map { String(format: "p%03d", $0) }
        let small = names.map { finding(.review, "\(root($0))/node_modules", 1) }
        let vm = unlabelled(small, projects: names)
        vm.applyProjectActivity(
            Dictionary(uniqueKeysWithValues: names.map { (root($0), ago(days: 50)) }),
            generation: vm.currentScanGeneration
        )
        let projects = try section(vm)
        XCTAssertEqual(projects.rows.count, 0)
        XCTAssertEqual(projects.hiddenSmallRowCount, 30)

        let all = try pick(ReviewPicks.allId, in: vm)
        let change = vm.togglePick(all)

        XCTAssertEqual(all.folderIds.count, 130)
        XCTAssertEqual(change, ReviewPickChange(count: 130, bytes: 130 * Self.mb))
        XCTAssertEqual(try cleanSet(vm), Set(small.map(\.path)))
    }

    // MARK: - Held rows

    func testWithoutProjectLabelsEveryRowIsHeldAndThereIsNoPick() throws {
        let vm = unlabelled(findings)

        XCTAssertFalse(vm.arePicksWaitingForLabels)
        XCTAssertEqual(try picks(vm), [])
        XCTAssertEqual(vm.leftOutText(for: try section(vm)), "All 6 dependency folders are recent or unchecked. Tick them one by one.")
    }

    func testARecentlyWrittenRowLeavesEveryPick() throws {
        let vm = loaded()
        markHot([atlasModules], in: vm)

        let found = try picks(vm)
        try addEveryPick(in: vm)

        let atlas = try row(atlasModules, in: vm).id
        XCTAssertTrue(found.allSatisfy { !$0.folderIds.contains(atlas) })
        XCTAssertFalse(vm.isSelected(path: atlasModules))
        XCTAssertEqual(try cleanSet(vm), [atlasTarget, npm, harborModules, pierVenv, lagoonModules])
    }

    /// No rule marks a dependency folder as an only copy today; the hold must win if one ever does.
    func testAPossibleOnlyCopyIsInNoPick() throws {
        let coveModules = Self.code + "/cove/node_modules"
        let vm = loaded(extra: [finding(.review, coveModules, 900, annotations: [.onlyDeviceBackup])])
        let cove = try row(coveModules, in: vm).id

        let found = try picks(vm)
        try addEveryPick(in: vm)

        XCTAssertFalse(found.isEmpty)
        XCTAssertTrue(found.allSatisfy { !$0.folderIds.contains(cove) })
        XCTAssertFalse(vm.isSelected(path: coveModules))
        XCTAssertFalse(try cleanSet(vm).contains(coveModules))
    }

    func testAPartlyHeldFolderJoinsWithoutItsHeldMember() throws {
        let heldMember = Self.code + "/dune/node_modules/a.bin"
        let freeMember = Self.code + "/dune/node_modules/b.bin"
        let vm = loaded(extra: [finding(.review, heldMember, 60), finding(.review, freeMember, 70)])
        markHot([heldMember], in: vm)
        let dune = try row(Self.code + "/dune/node_modules", in: vm)
        XCTAssertEqual(dune.record.itemCount, 2)

        let all = try pick(ReviewPicks.allId, in: vm)
        let announced = vm.pickAddition(all)
        let change = vm.togglePick(all)

        XCTAssertTrue(all.folderIds.contains(dune.id))
        XCTAssertEqual(announced.count, 5)
        XCTAssertEqual(announced.bytes, (500 + 400 + 300 + 20 + 70) * Self.mb)
        XCTAssertEqual(change, ReviewPickChange(count: announced.count, bytes: announced.bytes))
        XCTAssertTrue(vm.isSelected(path: freeMember))
        XCTAssertFalse(vm.isSelected(path: heldMember))
        XCTAssertFalse(try cleanSet(vm).contains(heldMember))
    }

    func testLeftOutLineCountsHeldDependencyFolders() throws {
        let vm = loaded()

        XCTAssertEqual(vm.leftOutText(for: try section(vm)), "2 left out: edited recently or not checked")

        markHot([atlasModules, harborModules, pierVenv, lagoonModules], in: vm)
        XCTAssertEqual(try picks(vm), [])
        XCTAssertEqual(vm.leftOutText(for: try section(vm)), "All 6 dependency folders are recent or unchecked. Tick them one by one.")
    }

    // MARK: - Labels still pending

    func testNoPickWhileLabelsArePending() throws {
        let vm = loaded()
        let all = try pick(ReviewPicks.allId, in: vm)
        let before = vm.selection.selectedFolderIds

        vm.applySnapshotLabelingCacheActivity()

        XCTAssertTrue(vm.arePicksWaitingForLabels)
        XCTAssertEqual(try picks(vm), [])
        XCTAssertNil(vm.leftOutText(for: try section(vm)))
        XCTAssertNil(vm.togglePick(all), "a button drawn before the wait must do nothing")
        XCTAssertEqual(vm.selection.selectedFolderIds, before)
    }

    func testALateHotLabelUnticksAPickedRowButNotAHandTickedOne() throws {
        let vm = loaded()
        try tickByHand(harborModules, in: vm)
        vm.togglePick(try pick(ReviewPicks.allId, in: vm))
        XCTAssertTrue(vm.isSelected(path: atlasModules))

        markHot([atlasModules, harborModules], in: vm)

        XCTAssertFalse(vm.isSelected(path: atlasModules), "ticked by the pick")
        XCTAssertTrue(vm.isSelected(path: harborModules), "ticked by hand")
        XCTAssertTrue(vm.isSelected(path: pierVenv))
        XCTAssertEqual(try pick(ReviewPicks.allId, in: vm).folderIds, try ids([pierVenv, lagoonModules], in: vm))
    }

    // MARK: - Label and clicks

    func testTheAnnouncedAdditionIsWhatTheSelectionGrowsBy() throws {
        let vm = loaded()

        for id in [ReviewPicks.kindId(".venv"), ReviewPicks.idleId(days: 90), ReviewPicks.allId] {
            let found = try pick(id, in: vm)
            let announced = vm.pickAddition(found)
            let count = vm.selectedCandidatesCount
            let bytes = vm.selectedCandidatesBytes
            XCTAssertGreaterThan(announced.count, 0, id)

            let change = vm.togglePick(found)

            XCTAssertEqual(vm.selectedCandidatesCount - count, announced.count, id)
            XCTAssertEqual(vm.selectedCandidatesBytes - bytes, announced.bytes, id)
            XCTAssertEqual(change, ReviewPickChange(count: announced.count, bytes: announced.bytes), id)
            XCTAssertTrue(vm.isPickTicked(try pick(id, in: vm)), id)
        }
        XCTAssertEqual(vm.selectedCandidatesCount, 6)
        XCTAssertEqual(vm.selectedCandidatesBytes, (600 + 200 + 500 + 400 + 300 + 20) * Self.mb)
        XCTAssertTrue(try picks(vm).allSatisfy { vm.isPickTicked($0) })
    }

    func testAPartlyTickedPickAddsTheRestAndNeverRemoves() throws {
        let vm = loaded()
        vm.togglePick(try pick(ReviewPicks.kindId(".venv"), in: vm))

        let all = try pick(ReviewPicks.allId, in: vm)
        XCTAssertEqual(vm.pickAddition(all).count, 3)
        XCTAssertEqual(vm.pickAddition(all).bytes, 920 * Self.mb)
        vm.togglePick(all)

        XCTAssertTrue(vm.isSelected(path: pierVenv))
        XCTAssertEqual(try cleanSet(vm), freePaths.union([atlasTarget, npm]))
    }

    func testASecondClickRemovesExactlyThePick() throws {
        let vm = loaded()
        vm.togglePick(try pick(ReviewPicks.allId, in: vm))

        let change = vm.togglePick(try pick(ReviewPicks.kindId("node_modules"), in: vm))

        XCTAssertEqual(change, ReviewPickChange(count: -3, bytes: -920 * Self.mb))
        XCTAssertEqual(try cleanSet(vm), [atlasTarget, npm, pierVenv])
    }

    /// Decided: a ticked pick is a checkbox over its rows, so the second click also unticks one ticked by hand before.
    func testTheSecondClickAlsoUnticksARowTickedByHandBefore() throws {
        let vm = loaded()
        try tickByHand(harborModules, in: vm)
        let all = try pick(ReviewPicks.allId, in: vm)
        XCTAssertEqual(vm.pickAddition(all).count, 3)

        XCTAssertEqual(vm.togglePick(all)?.count, 3)
        XCTAssertEqual(vm.togglePick(all)?.count, -4)

        XCTAssertFalse(vm.isSelected(path: harborModules))
        XCTAssertEqual(try cleanSet(vm), [atlasTarget, npm])
    }

    // MARK: - Filter and exclusion

    func testTicksSurviveAnOwnerFilterAndHiddenPicksDoNothing() throws {
        let vm = loaded()
        let all = try pick(ReviewPicks.allId, in: vm)
        let unfiltered = try picks(vm)
        vm.togglePick(all)
        let ticked = try cleanSet(vm)

        vm.setOwnerFilter(ScanDashboardViewModel.toolsChipId)
        XCTAssertEqual(vm.ownerFilter, ScanDashboardViewModel.toolsChipId)
        XCTAssertNil(vm.cleanSections.first { $0.group == .projects })
        XCTAssertNil(vm.togglePick(all))
        XCTAssertEqual(try cleanSet(vm), ticked)
        XCTAssertEqual(vm.hiddenSelectedCount, 5)

        vm.setOwnerFilter(ScanDashboardViewModel.projectsChipId)
        XCTAssertEqual(vm.ownerFilter, ScanDashboardViewModel.projectsChipId)
        XCTAssertEqual(try picks(vm), unfiltered)
        XCTAssertTrue(vm.isPickTicked(try pick(ReviewPicks.allId, in: vm)))

        vm.setOwnerFilter(nil)
        XCTAssertEqual(try cleanSet(vm), ticked)
    }

    func testAnExclusionDropsTheRowAndThePicksFollow() throws {
        let vm = loaded()
        vm.togglePick(try pick(ReviewPicks.allId, in: vm))
        let count = vm.selectedCandidatesCount

        vm.applyExclusions(of: [atlasModules])

        XCTAssertEqual(vm.selectedCandidatesCount, count - 1)
        XCTAssertEqual(try cleanSet(vm), [atlasTarget, npm, harborModules, pierVenv, lagoonModules])
        let all = try pick(ReviewPicks.allId, in: vm)
        XCTAssertEqual(all.folderIds, try ids([harborModules, pierVenv, lagoonModules], in: vm))
        XCTAssertTrue(vm.isPickTicked(all))
        XCTAssertEqual(try picks(vm).map(\.title), ["All", "node_modules", ".venv", "Idle 30+ days", "Idle 90+ days"])
    }

    // MARK: - Clean

    func testAPickSendsTheSameFindingsAsTickingEachRowByHand() throws {
        let picked = loaded()
        picked.togglePick(try pick(ReviewPicks.allId, in: picked))

        let byHand = loaded()
        for path in freePaths { try tickByHand(path, in: byHand) }

        XCTAssertEqual(try cleanSet(picked), try cleanSet(byHand))
        XCTAssertEqual(picked.selectedCandidatesBytes, byHand.selectedCandidatesBytes)
        XCTAssertEqual(picked.selectedReviewCount, byHand.selectedReviewCount)

        // By hand the user may also take held rows; a pick never does.
        for path in [quayModules, reefModules] { try tickByHand(path, in: byHand) }
        XCTAssertEqual(try cleanSet(byHand).subtracting(try cleanSet(picked)), [quayModules, reefModules])
    }
}
