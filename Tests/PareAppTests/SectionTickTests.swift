import XCTest
import PareCore
@testable import PareApp

/// The checkbox of a section takes its Review rows too, and never one that is held back or needs its own tick.
@MainActor
final class SectionTickTests: XCTestCase {

    private static let home = "/nonexistent/pare-section/home"
    private static let code = home + "/Code"
    private static let mb: Int64 = 1_000_000

    // Taken once the labels say they are free.
    private let playwright = home + "/Library/Caches/ms-playwright"
    private let simulator = home + "/Library/Developer/CoreSimulator/Caches"
    private let atlasModules = code + "/atlas/node_modules"
    private let atlasVenv = code + "/atlas/.venv"
    // Safe.
    private let npm = home + "/.npm/_cacache"
    private let acme = home + "/Library/Caches/com.acme.cache"
    private let atlasTarget = code + "/atlas/target"
    // Held once labelled: quay was edited an hour ago, nobody could check reef, dune has no label at all.
    private let quayModules = code + "/quay/node_modules"
    private let reefModules = code + "/reef/node_modules"
    private let duneModules = code + "/dune/node_modules"
    // Need their own tick whatever the labels say.
    private let atlasDist = code + "/atlas/dist"
    private let npx = home + "/.npm/_npx/abc"
    private let coursier = home + "/Library/Caches/coursier"
    private let deno = home + "/Library/Caches/deno"
    private let recordings = home + "/Documents/Zoom"
    private let editorState = home + "/Library/Application Support/Code/User/workspaceStorage/abc"
    private let maven = home + "/.m2/repository"
    private let archive = home + "/Library/Developer/Xcode/Archives/2026-01-01/Shop.xcarchive"
    private let notes = home + "/Library/Developer/Xcode/DerivedData/my notes"
    private let siteData = home + "/Library/Application Support/Google/Chrome/Default/Local Storage"
    private let installer = home + "/Downloads/Setup.dmg"

    private var free: Set<String> { [playwright, simulator, atlasModules, atlasVenv] }
    private var held: Set<String> { [quayModules, reefModules, duneModules] }
    private var ownTick: Set<String> {
        [atlasDist, npx, coursier, deno, recordings, editorState, maven, archive, notes, siteData, installer]
    }

    private var findings: [ScanFinding] {
        [
            finding(.userCaches, .review, playwright, 400),
            finding(.developerSimulatorCaches, .review, simulator, 300),
            finding(.projectArtifacts, .review, atlasModules, 500),
            finding(.projectArtifacts, .review, atlasVenv, 250),
            finding(.projectArtifacts, .review, atlasDist, 260),
            finding(.developerPackageCaches, .safe, npm, 200),
            finding(.userCaches, .safe, acme, 210),
            finding(.projectArtifacts, .safe, atlasTarget, 600),
            finding(.projectArtifacts, .review, quayModules, 220),
            finding(.projectArtifacts, .review, reefModules, 230),
            finding(.projectArtifacts, .review, duneModules, 240),
            finding(.developerPackageCaches, .review, npx, 110),
            finding(.userCaches, .review, coursier, 120),
            finding(.userCaches, .review, deno, 130),
            finding(.productivityCaches, .review, recordings, 140),
            finding(.developerPackageCaches, .review, editorState, 150),
            finding(.developerBuildArtifacts, .review, maven, 160),
            finding(.developerBuildArtifacts, .review, archive, 170),
            finding(.developerBuildArtifacts, .review, notes, 180),
            finding(.browserCaches, .review, siteData, 190),
            finding(.installerFiles, .review, installer, 100),
        ]
    }

    private func finding(_ category: ScanCategory, _ risk: RiskLevel, _ path: String, _ megabytes: Int64) -> ScanFinding {
        ScanFinding(
            category: category, riskLevel: risk, reason: "test", path: path, sizeBytes: megabytes * Self.mb,
            lastUsed: nil, confidence: 1
        )
    }

    private func edited(daysAgo days: Double) -> ProjectActivityLabel {
        ProjectActivityLabel(newestEditDate: Date().addingTimeInterval(-days * 86_400))
    }

    private var projectLabels: [String: ProjectActivityLabel] {
        [
            Self.code + "/atlas": edited(daysAgo: 40), Self.code + "/quay": edited(daysAgo: 0.04),
            Self.code + "/reef": ProjectActivityLabel(newestEditDate: nil),
        ]
    }

    private let cold = CacheActivityLabel(activity: .cold, newestEntryDate: Date().addingTimeInterval(-40 * 86_400))
    private let hot = CacheActivityLabel(activity: .hot, newestEntryDate: Date())

    /// Every finding old, except the ones named.
    private func cacheLabels(_ findings: [ScanFinding], hot hotPaths: Set<String> = []) -> [String: CacheActivityLabel] {
        Dictionary(uniqueKeysWithValues: findings.map { ($0.path, hotPaths.contains($0.path) ? hot : cold) })
    }

    /// Results as they are before any label landed.
    private func unlabelled(
        _ findings: [ScanFinding], projects: [String] = ["atlas", "quay", "reef", "dune"]
    ) -> ScanDashboardViewModel {
        let home = URL(fileURLWithPath: Self.home)
        let vm = ScanDashboardViewModel(
            cleanup: CleanupCoordinator(router: CleanupRouter(homeDirectory: home)),
            cacheActivityLabeler: { _ in [:] }, projectActivityLabeler: { _ in [:] }
        )
        vm.applySnapshotResults(ScanReport(findings: findings, summaries: []), owners: OwnerInputs(
            homeDirectory: home, installedApps: .empty, registeredRoots: [URL(fileURLWithPath: Self.code)],
            probe: SnapshotFixtures.FixtureProjectProbe(gitRoots: Set(projects.map { Self.code + "/" + $0 }), markerRoots: [])
        ))
        return vm
    }

    private func loaded(_ findings: [ScanFinding]? = nil, hot: Set<String> = []) -> ScanDashboardViewModel {
        let findings = findings ?? self.findings
        let vm = unlabelled(findings)
        vm.applyProjectActivity(projectLabels, generation: vm.currentScanGeneration)
        vm.applyCacheActivity(cacheLabels(findings, hot: hot), generation: vm.currentScanGeneration)
        return vm
    }

    private func section(_ group: CleanCategory, in vm: ScanDashboardViewModel) throws -> CleanSection {
        try XCTUnwrap(vm.cleanSections.first { $0.group == group }, "\(group)")
    }

    private func ticked(_ vm: ScanDashboardViewModel) -> Set<String> {
        Set(vm.selectedFindingsForClean().map(\.path))
    }

    private func toggleByHand(_ path: String, in vm: ScanDashboardViewModel) throws {
        let id = try XCTUnwrap(vm.selection.folderIdByPath[path], path)
        vm.toggleFolder(ScanDashboardViewModel.folderRow(try XCTUnwrap(vm.cleanRows.first { $0.id == id }, path)))
    }

    // MARK: - The cycle

    func testAClickTakesReviewRowsThenClearsThenTakesThemAgain() throws {
        let vm = loaded()
        let projects = try section(.projects, in: vm)
        let all: Set<String> = [atlasTarget, atlasModules, atlasVenv]
        let others: Set<String> = [npm, acme]
        XCTAssertEqual(ticked(vm), others.union([atlasTarget]), "the default: Safe rows")

        vm.toggleCleanSection(projects)
        XCTAssertEqual(ticked(vm), others.union(all))
        XCTAssertTrue(vm.sectionTick(projects).clears)

        vm.toggleCleanSection(projects)
        XCTAssertEqual(ticked(vm), others)
        XCTAssertEqual(vm.cleanSelectionState(projects), .none)

        vm.toggleCleanSection(projects)
        XCTAssertEqual(ticked(vm), others.union(all))
    }

    func testEverySectionTakesExactlyItsFreeRows() {
        let vm = loaded()

        for section in vm.cleanSections { vm.toggleCleanSection(section) }

        XCTAssertEqual(ticked(vm), free.union([npm, acme, atlasTarget]))
    }

    func testAClickThatClearsAlsoClearsAHeldRowTickedByHand() throws {
        let vm = loaded()
        try toggleByHand(quayModules, in: vm)
        let projects = try section(.projects, in: vm)

        vm.toggleCleanSection(projects)
        XCTAssertTrue(ticked(vm).isSuperset(of: [quayModules, atlasModules]))
        vm.toggleCleanSection(projects)

        XCTAssertEqual(vm.cleanSelectionState(projects), .none)
    }

    // MARK: - Never taken

    /// Clicks every header and fold through its whole cycle in each state the labels can be in.
    func testNoRowThatNeedsItsOwnTickIsEverTickedInAnyLabelState() {
        typealias Prepare = @MainActor (ScanDashboardViewModel) -> Void
        let projectLabels = self.projectLabels
        let dates = cacheLabels(findings)
        let project: Prepare = { $0.applyProjectActivity(projectLabels, generation: $0.currentScanGeneration) }
        let cache: Prepare = { $0.applyCacheActivity(dates, generation: $0.currentScanGeneration) }
        let states: [(name: String, prepare: Prepare, takesReview: Bool)] = [
            ("no label asked for", { _ in }, false),
            ("waiting for both", { $0.applySnapshotLabelingCacheActivity() }, false),
            ("waiting, projects landed", { $0.applySnapshotLabelingCacheActivity(); project($0) }, false),
            ("projects only", project, true),
            ("caches only", cache, true),
            ("empty labels", {
                $0.applyProjectActivity([:], generation: $0.currentScanGeneration)
                $0.applyCacheActivity([:], generation: $0.currentScanGeneration)
            }, false),
            ("all landed", { project($0); cache($0) }, true),
            ("landed, then a rescan", {
                project($0)
                cache($0)
                $0.applySnapshotScanning(step: 1, completed: 1, total: 36, title: "")
            }, false),
        ]
        for state in states {
            let vm = unlabelled(findings)
            state.prepare(vm)
            var reviewTaken: Set<String> = []
            for _ in 0..<4 {
                for section in vm.cleanSections {
                    vm.toggleCleanSection(section)
                    XCTAssertTrue(ticked(vm).isDisjoint(with: ownTick.union(held)), "\(state.name): \(section.group)")
                    reviewTaken.formUnion(ticked(vm).intersection(free))
                    vm.toggleSmallRows(section)
                    XCTAssertTrue(ticked(vm).isDisjoint(with: ownTick.union(held)), "\(state.name): \(section.group) fold")
                    XCTAssertTrue(vm.selection.selectedPaths.isEmpty, "\(state.name): no held member either")
                }
            }
            XCTAssertEqual(!reviewTaken.isEmpty, state.takesReview, "\(state.name): \(reviewTaken)")
        }
    }

    func testARecentlyWrittenReviewCacheStaysOut() throws {
        let vm = loaded(hot: [playwright])

        for section in vm.cleanSections { vm.toggleCleanSection(section) }

        XCTAssertFalse(ticked(vm).contains(playwright))
        XCTAssertTrue(ticked(vm).contains(simulator), "control: an old one is taken")
    }

    func testAFolderJoinsWithoutItsHeldMembers() throws {
        let (old, recent) = (playwright + "/chromium-1", playwright + "/webkit-1")
        let vm = loaded([finding(.userCaches, .review, old, 90), finding(.userCaches, .review, recent, 80)], hot: [recent])

        vm.toggleCleanSection(try section(.appCaches, in: vm))

        XCTAssertEqual(ticked(vm), [old])
        XCTAssertNotNil(vm.sectionTick(try section(.appCaches, in: vm)).leftOutNote)
    }

    /// The labeler runs out of time on big folders: no date means nobody looked.
    func testAReviewCacheWithoutALastWriteDateStaysOut() throws {
        let vm = unlabelled(findings)
        let unread = CacheActivityLabel(activity: .warm, newestEntryDate: nil)
        vm.applyCacheActivity([playwright: unread, npm: cold], generation: vm.currentScanGeneration)

        for section in vm.cleanSections { vm.toggleCleanSection(section) }

        XCTAssertFalse(ticked(vm).contains(playwright), "unknown date")
        XCTAssertFalse(ticked(vm).contains(simulator), "no label")
    }

    func testAnArtifactOutsideEveryKnownProjectStaysOut() {
        let stray = Self.home + "/Elsewhere/node_modules"
        let vm = loaded([finding(.projectArtifacts, .review, stray, 100)])

        for section in vm.cleanSections { vm.toggleCleanSection(section) }

        XCTAssertEqual(ticked(vm), [])
    }

    func testSiteDataAndOldVersionsKeepTheSafeRowsOnlyRule() throws {
        let oldCopy = Self.home + "/Applications/Tidepool 1.app"
        let vm = loaded(findings + [finding(.applications, .safe, oldCopy, 100)])
        let versions = try section(.oldVersions, in: vm)
        let site = try section(.siteData, in: vm)
        XCTAssertTrue(versions.safeFolderIds.count == 1 && versions.folderIds.count == 2)

        XCTAssertFalse(vm.sectionTick(site).isOffered, "no checkbox where a click does nothing")
        vm.toggleCleanSection(site)
        vm.toggleCleanSection(versions)
        XCTAssertFalse(vm.isSelected(path: oldCopy))
        vm.toggleCleanSection(versions)

        XCTAssertTrue(vm.isSelected(path: oldCopy))
        XCTAssertFalse(vm.isSelected(path: installer))
        XCTAssertFalse(vm.isSelected(path: siteData))
    }

    // MARK: - Labels that land late

    func testALateLabelUnticksWhatTheClickTickedAndKeepsWhatTheUserTicked() throws {
        let vm = loaded()
        try toggleByHand(simulator, in: vm)
        // Clicked on and off again: the section's tick must not inherit that click.
        try toggleByHand(playwright, in: vm)
        try toggleByHand(playwright, in: vm)
        // Off, so that the click on Developer tools has something to tick.
        try toggleByHand(npm, in: vm)
        for section in vm.cleanSections { vm.toggleCleanSection(section) }
        XCTAssertTrue(ticked(vm).isSuperset(of: free))

        vm.applyCacheActivity(cacheLabels(findings, hot: [playwright, simulator]), generation: vm.currentScanGeneration)
        vm.applyProjectActivity([Self.code + "/atlas": edited(daysAgo: 0.04)], generation: vm.currentScanGeneration)

        XCTAssertFalse(vm.isSelected(path: playwright))
        XCTAssertFalse(vm.isSelected(path: atlasModules))
        XCTAssertFalse(vm.isSelected(path: atlasVenv))
        XCTAssertFalse(vm.isSelected(path: atlasTarget))
        XCTAssertTrue(vm.isSelected(path: simulator), "ticked by hand")
    }

    func testBeforeTheLabelsAClickTakesSafeRowsAndALateLabelStillUnticksThem() throws {
        let vm = unlabelled(findings)
        vm.applySnapshotLabelingCacheActivity()
        let caches = try section(.appCaches, in: vm)
        XCTAssertEqual(vm.sectionTick(caches).leftOutNote, SectionTick.waitingNote)
        try toggleByHand(acme, in: vm)

        vm.toggleCleanSection(caches)
        XCTAssertTrue(vm.isSelected(path: acme))
        XCTAssertFalse(vm.isSelected(path: playwright))

        vm.applyCacheActivity(cacheLabels(findings, hot: [acme]), generation: vm.currentScanGeneration)
        XCTAssertFalse(vm.isSelected(path: acme))
    }

    func testAButtonDrawnBeforeTheLabelCannotTickARowHeldByNow() throws {
        let vm = loaded()
        let drawn = try section(.appCaches, in: vm)
        XCTAssertTrue(vm.sectionTick(drawn).takesReview)

        vm.applyCacheActivity(cacheLabels(findings, hot: [playwright]), generation: vm.currentScanGeneration)
        vm.toggleCleanSection(drawn)
        vm.toggleCleanSection(drawn)

        XCTAssertFalse(vm.isSelected(path: playwright))
    }

    // MARK: - Folded, capped and filtered rows

    func testTheFoldTakesItsOwnReviewRowsOnly() throws {
        let (cypress, selenium) = (Self.home + "/Library/Caches/Cypress", Self.home + "/Library/Caches/selenium")
        let vm = loaded([
            finding(.userCaches, .review, playwright, 400),
            finding(.userCaches, .review, cypress, 20), finding(.userCaches, .review, selenium, 10),
        ])
        let caches = try section(.appCaches, in: vm)
        XCTAssertEqual(caches.smallRowCount, 2)

        vm.toggleSmallRows(caches)
        XCTAssertEqual(ticked(vm), [cypress, selenium])
        XCTAssertTrue(vm.smallRowsTick(caches).clears)

        vm.toggleCleanSection(caches)
        XCTAssertEqual(ticked(vm), [playwright, cypress, selenium])

        vm.toggleSmallRows(caches)
        XCTAssertEqual(ticked(vm), [playwright])
    }

    func testRowsPastTheCapCountAsPartOfTheSection() throws {
        let names = (0..<130).map { "p\($0)" }
        let paths = names.map { "\(Self.code)/\($0)/node_modules" }
        let vm = unlabelled(paths.map { finding(.projectArtifacts, .review, $0, 60) }, projects: names)
        vm.applyProjectActivity(
            Dictionary(uniqueKeysWithValues: names.map { ("\(Self.code)/\($0)", edited(daysAgo: 40)) }),
            generation: vm.currentScanGeneration
        )
        let projects = try section(.projects, in: vm)
        XCTAssertEqual(projects.hiddenRowCount, 30)

        vm.toggleCleanSection(projects)

        XCTAssertEqual(ticked(vm), Set(paths))
    }

    func testAnOwnerFilterLimitsTheClickToWhatIsListed() throws {
        let vm = loaded()
        vm.setOwnerFilter(ScanDashboardViewModel.toolsChipId)
        XCTAssertEqual(vm.ownerFilter, ScanDashboardViewModel.toolsChipId)
        vm.clearSelection()

        vm.toggleCleanSection(try section(.developerTools, in: vm))

        XCTAssertEqual(ticked(vm), [npm], "the simulator cache belongs to Xcode, which the filter hides")
    }

    // MARK: - Words

    func testTheCheckboxSaysWhatAClickDoes() throws {
        let vm = loaded()
        let projects = try section(.projects, in: vm)
        XCTAssertEqual(vm.sectionTick(projects).help, "Select all, Review included.\nSome rows need their own tick.")
        XCTAssertEqual(
            vm.sectionTick(projects).label(title: "Projects"),
            "Select all in Projects, Review included. Some rows need their own tick."
        )

        vm.toggleCleanSection(projects)
        XCTAssertEqual(vm.sectionTick(projects).help, "Untick all.\nSome rows need their own tick.")

        let alone = loaded([finding(.userCaches, .review, playwright, 400), finding(.developerPackageCaches, .safe, npm, 200)])
        XCTAssertEqual(alone.sectionTick(try section(.appCaches, in: alone)).help, "Select all, Review included.")
        let tools = try section(.developerTools, in: alone)
        XCTAssertEqual(alone.sectionTick(tools).label(title: "Developer tools"), "Untick all in Developer tools")
        alone.toggleCleanSection(tools)
        XCTAssertEqual(alone.sectionTick(tools).help, "Select all.")

        let site = loaded(findings)
        site.clearSelection()
        site.applySnapshotLabelingCacheActivity()
        XCTAssertEqual(
            site.sectionTick(try section(.projects, in: site)).help, "Select safe rows.\n\(SectionTick.waitingNote)")
    }

    // MARK: - What does not change

    func testTheCleansReviewStillWarnsAboutReviewRowsTickedByASection() throws {
        let vm = loaded()
        vm.toggleCleanSection(try section(.projects, in: vm))

        XCTAssertEqual(vm.selectedReviewNotice, "2 Review items. Check them first.")
        let review = try XCTUnwrap(vm.makeCleanReview())
        let shown = review.groups.first { $0.category == .projects }?.rows.filter(\.isReview).map(\.folderPath) ?? []
        XCTAssertEqual(Set(shown), [atlasModules, atlasVenv], "listed one by one, never folded")
    }

    func testSelectSafeItemsStillTakesNoReviewRow() {
        let vm = loaded()
        vm.selectAllSafe()
        XCTAssertEqual(ticked(vm), [npm, acme, atlasTarget])
    }
}
