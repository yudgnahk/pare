import AppKit
import XCTest
import PareCore
@testable import PareApp

/// The clean list, owner chips and fold rows are views of the same folder rows: no bulk tick may reach
/// review, hot, advanced or explain-only rows, and nothing here may change what a clean would trash.
@MainActor
final class CleanListBrowseTests: XCTestCase {

    private static let home = "/nonexistent/pare-clean-list/home"
    private static let mb: Int64 = 1_000_000
    private let chromeCache = home + "/Library/Caches/Google/Chrome/Default/Cache/f1"
    private let chromeSite = home + "/Library/Application Support/Google/Chrome/Default/Local Storage/x"
    private let small = home + "/Library/Caches/com.acme.small/blob"
    private let smallHot = home + "/Library/Caches/com.acme.hot/blob"
    private let crashLog = home + "/Library/Logs/DiagnosticReports/r.ips"
    private let npm = home + "/.npm/_cacache/a"
    private let shopNext = home + "/Code/shop/.next"
    private let shopModules = home + "/Code/shop/node_modules"
    private let installer = home + "/Downloads/Setup.dmg"
    private let goModules = home + "/go/pkg/mod/x"
    private let swap = "/private/var/vm"
    private let chromeApp = URL(fileURLWithPath: "/nonexistent/pare-clean-list/Applications/Google Chrome.app")

    private var findings: [ScanFinding] {
        [
            finding(.browserCaches, .safe, chromeCache, 200 * Self.mb),
            finding(.browserCaches, .review, chromeSite, 3_000 * Self.mb),
            finding(.userCaches, .safe, small, 10 * Self.mb),
            finding(.userCaches, .safe, smallHot, 20 * Self.mb),
            finding(.logsAndCrashReports, .safe, crashLog, 5 * Self.mb),
            finding(.developerPackageCaches, .safe, npm, 500 * Self.mb),
            finding(.projectArtifacts, .safe, shopNext, 300 * Self.mb),
            finding(.projectArtifacts, .review, shopModules, 800 * Self.mb),
            finding(.installerFiles, .review, installer, 30 * Self.mb),
            finding(.developerPackageCaches, .advanced, goModules, 4_000 * Self.mb),
            ScanFinding(
                category: .diagnostics, riskLevel: .advanced, reason: "swap", path: swap, sizeBytes: 999,
                lastUsed: nil, confidence: 1, annotations: [.explainOnly(action: "Restart")]
            ),
        ]
    }

    private var report: ScanReport { ScanReport(findings: findings, summaries: []) }

    private var inputs: OwnerInputs {
        OwnerInputs(
            homeDirectory: URL(fileURLWithPath: Self.home),
            installedApps: InstalledAppIndex(
                namesByBundleID: ["com.google.chrome": "Google Chrome"],
                appURLsByBundleID: ["com.google.chrome": chromeApp]
            ),
            registeredRoots: [URL(fileURLWithPath: Self.home + "/Code")],
            probe: SnapshotFixtures.FixtureProjectProbe(gitRoots: [Self.home + "/Code/shop"], markerRoots: [])
        )
    }

    private func loaded() -> ScanDashboardViewModel {
        let vm = ScanDashboardViewModel()
        vm.applySnapshotResults(report, owners: inputs)
        return vm
    }

    private func markHot(_ path: String, in vm: ScanDashboardViewModel) {
        vm.applyCacheActivity(
            [path: CacheActivityLabel(activity: .hot, newestEntryDate: Date())], generation: vm.currentScanGeneration
        )
    }

    private func section(_ group: CleanCategory, in vm: ScanDashboardViewModel) throws -> CleanSection {
        try XCTUnwrap(vm.cleanSections.first { $0.group == group }, "\(group)")
    }

    private func allRows(_ vm: ScanDashboardViewModel) -> [CleanRow] {
        vm.cleanSections.flatMap { $0.rows + $0.smallRows }
    }

    private func row(_ path: String, in vm: ScanDashboardViewModel) throws -> CleanRow {
        try XCTUnwrap(vm.cleanRows.first {
            path == $0.record.folderPath || path.hasPrefix($0.record.folderPath + "/")
        }, path)
    }

    private func cleanSets(_ vm: ScanDashboardViewModel) throws -> [Set<String>] {
        try [PendingCleanup.quick, .deep, .selected].map { Set(try XCTUnwrap(vm.findingsToClean(for: $0)).map(\.path)) }
    }

    private var reviewPaths: Set<String> { [chromeSite, shopModules, installer] }

    // MARK: - Groups

    func testRowsLandInTheirCleanCategory() throws {
        let vm = loaded()

        XCTAssertEqual(vm.cleanSections.map(\.group), [.appCaches, .developerTools, .projects, .siteData, .oldVersions, .system, .sizeOnly])
        XCTAssertEqual(try row(chromeCache, in: vm).group, .appCaches)
        XCTAssertEqual(try row(small, in: vm).group, .appCaches)
        XCTAssertEqual(try row(crashLog, in: vm).group, .system)
        XCTAssertEqual(try row(npm, in: vm).group, .developerTools)
        XCTAssertEqual(try row(shopNext, in: vm).group, .projects)
        XCTAssertEqual(try row(shopModules, in: vm).group, .projects)
        XCTAssertEqual(try row(chromeSite, in: vm).group, .siteData)
        XCTAssertEqual(try row(installer, in: vm).group, .oldVersions)
        XCTAssertEqual(try row(goModules, in: vm).group, .sizeOnly)
        XCTAssertFalse(vm.cleanRows.contains { $0.record.folderPath.hasPrefix(swap) })
    }

    /// The production label is Review; the row stays unticked but is a cache, not site data.
    func testAReviewDiskCacheSitsWithAppCachesAndDoesNotWarnAboutSignIn() throws {
        let vm = ScanDashboardViewModel(
            cleanup: CleanupCoordinator(router: CleanupRouter(homeDirectory: URL(fileURLWithPath: Self.home)))
        )
        let cache = Self.home + "/Library/Caches/Google/Chrome/Default/Cache"
        vm.applySnapshotResults(ScanReport(findings: [
            finding(.browserCaches, .review, cache, 200 * Self.mb),
            finding(.browserCaches, .review, chromeSite, 3_000 * Self.mb),
        ], summaries: []), owners: inputs)

        XCTAssertEqual(try row(cache, in: vm).group, .appCaches)
        XCTAssertEqual(ScanDashboardViewModel.rowTitle(try row(cache, in: vm)), "Chrome · cache")
        XCTAssertEqual(try row(chromeSite, in: vm).group, .siteData)
        XCTAssertFalse(ScanDashboardViewModel.reviewHelp(.appCaches).contains("sign you out"))
        XCTAssertTrue(ScanDashboardViewModel.reviewHelp(.siteData).contains("sign you out"))
        XCTAssertFalse(vm.isSelected(path: cache))
    }

    func testTotalsCoverEveryFolderIncludingFoldedOnes() throws {
        let vm = loaded()
        let aggregate = FolderRollup.buildAggregate(from: findings)
        let ids = vm.cleanSections.flatMap(\.folderIds)
        let reclaimable = findings.filter { $0.riskLevel != .advanced }.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let selectable = vm.cleanSections.filter(\.group.isSelectable)

        XCTAssertEqual(ids.count, Set(ids).count)
        XCTAssertEqual(Set(ids), Set(aggregate.recordsByFolderId.keys))
        XCTAssertEqual(selectable.reduce(Int64(0)) { $0 + $1.totalBytes }, reclaimable)
        XCTAssertEqual(try section(.sizeOnly, in: vm).totalBytes, 4_000 * Self.mb)
        XCTAssertEqual(try section(.appCaches, in: vm).smallBytes, 30 * Self.mb)
        XCTAssertEqual(vm.allChipBytes, reclaimable)
    }

    func testExpansionDefaultsAndToggles() {
        let vm = loaded()

        XCTAssertFalse(vm.isCleanExpanded(.appCaches))
        XCTAssertFalse(vm.isCleanExpanded(.siteData))
        XCTAssertFalse(vm.isCleanExpanded(.sizeOnly))
        XCTAssertFalse(vm.isSmallRowsExpanded(.appCaches))

        vm.toggleCleanExpanded(.appCaches)
        vm.toggleCleanExpanded(.sizeOnly)
        vm.toggleSmallRowsExpanded(.appCaches)

        XCTAssertTrue(vm.isCleanExpanded(.appCaches))
        XCTAssertTrue(vm.isCleanExpanded(.sizeOnly))
        XCTAssertTrue(vm.isSmallRowsExpanded(.appCaches))

        vm.toggleCleanExpanded(.appCaches)
        XCTAssertFalse(vm.isCleanExpanded(.appCaches))
    }

    // MARK: - Bulk ticks

    func testGroupTickSelectsSafeIdsOnlyAndUntickRemovesThem() {
        let vm = loaded()
        for section in vm.cleanSections where section.isSelectable {
            vm.clearSelection()

            vm.toggleCleanSection(section)

            XCTAssertEqual(vm.selection.selectedFolderIds, section.safeFolderIds, "\(section.group)")
            let holdsReview = section.folderIds != section.safeFolderIds
            XCTAssertEqual(vm.cleanSelectionState(section), holdsReview ? .partial : .all, "\(section.group)")
            XCTAssertEqual(vm.selectedReviewCount, 0, "\(section.group)")
            XCTAssertTrue(reviewPaths.allSatisfy { !vm.isSelected(path: $0) }, "\(section.group)")

            vm.toggleCleanSection(section)

            XCTAssertTrue(vm.selection.selectedFolderIds.isEmpty, "\(section.group)")
        }
    }

    func testCategoriesWithoutSafeRowsTickNothingInBulk() throws {
        let vm = loaded()
        vm.clearSelection()

        for group in [CleanCategory.siteData, .oldVersions, .sizeOnly] {
            let section = try self.section(group, in: vm)
            XCTAssertFalse(section.isSelectable, "\(group)")
            XCTAssertFalse(vm.canToggleCleanSection(section), "\(group): no checkbox where a click does nothing")
            XCTAssertFalse(vm.canToggleSmallRows(section), "\(group)")
            vm.toggleCleanSection(section)
            vm.toggleSmallRows(section)
        }

        XCTAssertEqual(vm.selectedCandidatesCount, 0)
    }

    func testCategoryMarkIsPartialWhileAReviewRowIsLeftOutAndClearsThemAll() throws {
        let vm = loaded()
        let projects = try section(.projects, in: vm)
        XCTAssertEqual(vm.cleanSelectionState(projects), .partial)
        XCTAssertEqual(vm.cleanSelectHelp(safeFolderIds: projects.safeFolderIds), "Untick all")

        vm.toggleFolder(ScanDashboardViewModel.folderRow(try row(shopModules, in: vm)))
        XCTAssertEqual(vm.cleanSelectionState(projects), .all)
        XCTAssertEqual(vm.cleanSizeText(projects), ScanReportPresenter.formatBytes(1_100 * Self.mb), "one size once all is ticked")

        vm.toggleCleanSection(projects)
        XCTAssertEqual(vm.cleanSelectionState(projects), .none)
        XCTAssertEqual(vm.cleanSelectHelp(safeFolderIds: projects.safeFolderIds), "Select safe folders")
        XCTAssertTrue(vm.isSelected(path: npm), "other categories keep their ticks")
    }

    func testAReviewOnlyCategoryGetsACheckboxOnceSomethingInItIsTicked() throws {
        let vm = loaded()
        let siteData = try section(.siteData, in: vm)

        vm.toggleFolder(ScanDashboardViewModel.folderRow(try row(chromeSite, in: vm)))
        XCTAssertTrue(vm.canToggleCleanSection(siteData))

        vm.toggleCleanSection(siteData)
        XCTAssertFalse(vm.isSelected(path: chromeSite))
        XCTAssertFalse(vm.canToggleCleanSection(siteData))
    }

    func testACategoryWhoseSafeRowsAreAllHeldHasNoCheckbox() throws {
        let vm = loaded()
        markHot(npm, in: vm)
        let tools = try section(.developerTools, in: vm)
        XCTAssertFalse(vm.canToggleCleanSection(tools))

        vm.toggleFolder(ScanDashboardViewModel.folderRow(try row(npm, in: vm)))
        XCTAssertEqual(vm.cleanSelectionState(tools), .all)
        XCTAssertTrue(vm.canToggleCleanSection(tools))
    }

    func testSizeOnlyRowCannotBeTicked() throws {
        let vm = loaded()
        let go = try row(goModules, in: vm)
        let before = vm.selection.selectedFolderIds

        vm.toggleFolder(ScanDashboardViewModel.folderRow(go))

        XCTAssertFalse(ScanDashboardViewModel.folderRow(go).isSelectable)
        XCTAssertEqual(vm.selection.selectedFolderIds, before)
        XCTAssertFalse(try XCTUnwrap(vm.findingsToClean(for: .selected)).map(\.path).contains(goModules))
    }

    func testFoldTickSelectsSmallSafeIdsAndNeverAHotRow() throws {
        let vm = loaded()
        markHot(smallHot, in: vm)
        let apps = try section(.appCaches, in: vm)
        vm.clearSelection()

        XCTAssertEqual(Set(apps.smallRows.map(\.record.folderPath)).count, 2)
        vm.toggleSmallRows(apps)

        XCTAssertTrue(vm.selection.selectedFolderIds.isSubset(of: apps.smallSafeFolderIds))
        XCTAssertTrue(vm.isSelected(path: small))
        XCTAssertFalse(vm.isSelected(path: smallHot))
        XCTAssertFalse(vm.isSelected(path: chromeCache))
        XCTAssertFalse(vm.isSelected(path: crashLog))
        XCTAssertEqual(vm.smallRowsSelectionState(apps), .partial)

        vm.toggleCleanSection(apps)
        XCTAssertFalse(vm.isSelected(path: smallHot))
        XCTAssertTrue(vm.isSelected(path: chromeCache))
    }

    // MARK: - Owner chips

    func testChipFilterShowsOneOwnerAndRecomputesSizes() throws {
        let vm = loaded()

        vm.setOwnerFilter("app:chrome")

        XCTAssertEqual(vm.ownerFilter, "app:chrome")
        XCTAssertTrue(allRows(vm).allSatisfy { $0.owner.key == "app:chrome" })
        XCTAssertEqual(vm.cleanSections.map(\.group), [.appCaches, .siteData])
        XCTAssertEqual(try section(.appCaches, in: vm).totalBytes, 200 * Self.mb)
        XCTAssertEqual(try section(.siteData, in: vm).totalBytes, 3_000 * Self.mb)
        XCTAssertEqual(vm.cleanSizeText(try section(.appCaches, in: vm)), ScanReportPresenter.formatBytes(200 * Self.mb))
    }

    func testTheBarCountsWhatTheChipHides() throws {
        let vm = loaded()
        XCTAssertEqual(vm.selectionTitle, "6 selected")

        vm.setOwnerFilter("app:chrome")
        XCTAssertEqual(vm.hiddenSelectedCount, 5)
        XCTAssertEqual(vm.selectionTitle, "6 selected · 5 not shown")

        vm.toggleFolder(ScanDashboardViewModel.folderRow(try row(chromeSite, in: vm)))
        XCTAssertEqual(vm.selectionTitle, "7 selected · 5 not shown", "a visible tick is not a hidden one")

        vm.setOwnerFilter(nil)
        XCTAssertEqual(vm.selectionTitle, "7 selected")
        vm.clearSelection()
        XCTAssertEqual(vm.selectionTitle, "Nothing selected")
    }

    /// Held members of a shown row are counted only when ticked, as in the total.
    func testHiddenCountLeavesOutHeldRowsUntilTheyAreTicked() throws {
        let vm = loaded()
        markHot(smallHot, in: vm)
        vm.setOwnerFilter("app:chrome")
        XCTAssertEqual(vm.selectionTitle, "5 selected · 4 not shown")

        vm.toggleSelection(path: smallHot)
        XCTAssertEqual(vm.selectionTitle, "6 selected · 5 not shown")
    }

    func testFilteredGroupTickTicksOnlyVisibleSafeIds() throws {
        let vm = loaded()
        let chromeId = try row(chromeCache, in: vm).id
        vm.setOwnerFilter("app:chrome")
        vm.clearSelection()

        vm.toggleCleanSection(try section(.appCaches, in: vm))

        XCTAssertEqual(vm.selection.selectedFolderIds, [chromeId])
        XCTAssertFalse(vm.isSelected(path: chromeSite))
        XCTAssertFalse(vm.isSelected(path: small))
    }

    func testProjectsAndToolsShareOneChipEach() throws {
        let vm = loaded()
        let ids = vm.ownerChips.map(\.id)

        XCTAssertTrue(ids.contains(ScanDashboardViewModel.projectsChipId))
        XCTAssertTrue(ids.contains(ScanDashboardViewModel.toolsChipId))
        XCTAssertEqual(ids.count, Set(ids).count)
        let tools = try XCTUnwrap(vm.ownerChips.first { $0.id == ScanDashboardViewModel.toolsChipId })
        XCTAssertEqual(tools.title, "Dev tools", "the Developer tools category is larger, so the names must differ")
        XCTAssertEqual(tools.bytes, 500 * Self.mb, "size-only Go is not reclaimable")
        XCTAssertEqual(vm.ownerChips.map(\.bytes), vm.ownerChips.map(\.bytes).sorted(by: >))

        vm.setOwnerFilter(ScanDashboardViewModel.projectsChipId)
        XCTAssertTrue(allRows(vm).allSatisfy { $0.owner.kind == .project })
        XCTAssertEqual(Set(allRows(vm).map(\.record.folderPath)), [shopNext, shopModules])

        vm.setOwnerFilter(ScanDashboardViewModel.toolsChipId)
        XCTAssertEqual(vm.cleanSections.map(\.group), [.developerTools, .sizeOnly])
    }

    func testChipsAreTheBigOwnersPlusOther() throws {
        let vm = loaded()
        let other = try XCTUnwrap(vm.otherChip)

        XCTAssertEqual(vm.chips.map(\.id), ["app:chrome", ScanDashboardViewModel.projectsChipId, ScanDashboardViewModel.toolsChipId])
        XCTAssertEqual(vm.chips.reduce(other.bytes) { $0 + $1.bytes }, vm.allChipBytes)
        XCTAssertEqual(other.bytes, 65 * Self.mb)
    }

    func testUnknownChipIsIgnored() {
        let vm = loaded()

        vm.setOwnerFilter("app:not-here")

        XCTAssertNil(vm.ownerFilter)
        XCTAssertEqual(vm.cleanSections.count, 7)
    }

    func testSelectionSurvivesFilterChanges() throws {
        let vm = loaded()
        vm.toggleFolder(ScanDashboardViewModel.folderRow(try row(shopModules, in: vm)))
        vm.toggleSelection(path: crashLog)
        let before = vm.selection

        for chip in [ScanDashboardViewModel.toolsChipId, "app:chrome", nil] {
            vm.setOwnerFilter(chip)
            XCTAssertEqual(vm.selection.selectedFolderIds, before.selectedFolderIds, chip ?? "All")
            XCTAssertEqual(vm.selection.selectedPaths, before.selectedPaths, chip ?? "All")
            XCTAssertEqual(vm.selectedCandidatesBytes, before.selectedBytes, chip ?? "All")
        }
    }

    func testFilterResetsOnANewScan() {
        let vm = loaded()
        vm.setOwnerFilter("app:chrome")

        vm.applySnapshotResults(report, owners: inputs)

        XCTAssertNil(vm.ownerFilter)
        XCTAssertEqual(vm.cleanSections.map(\.group), [.appCaches, .developerTools, .projects, .siteData, .oldVersions, .system, .sizeOnly])
    }

    // MARK: - Clean sets

    func testListChangesNeverChangeWhatCleansWouldTrash() throws {
        let vm = loaded()
        markHot(smallHot, in: vm)
        let before = try cleanSets(vm)

        vm.setOwnerFilter(ScanDashboardViewModel.toolsChipId)
        vm.toggleSmallRowsExpanded(.appCaches)
        vm.toggleCleanExpanded(.sizeOnly)
        vm.setOwnerFilter("app:chrome")
        vm.setOwnerFilter(nil)

        XCTAssertEqual(try cleanSets(vm), before)
        XCTAssertEqual(before[0], Set(findings.map(\.path)).subtracting([smallHot]))
        XCTAssertEqual(before[1], before[0])
        XCTAssertEqual(before[2], [chromeCache, small, crashLog, npm, shopNext])
    }

    // MARK: - Headers, rows and cards

    func testHeaderShowsSelectedOverTotal() throws {
        let vm = loaded()
        let format = ScanReportPresenter.formatBytes

        XCTAssertEqual(vm.cleanSizeText(try section(.appCaches, in: vm)), format(230 * Self.mb))
        XCTAssertEqual(vm.cleanSizeText(try section(.projects, in: vm)), "\(format(300 * Self.mb)) / \(format(1_100 * Self.mb))")
        XCTAssertEqual(vm.cleanSizeText(try section(.siteData, in: vm)), "0 / \(format(3_000 * Self.mb))")
        XCTAssertEqual(vm.cleanSizeText(try section(.sizeOnly, in: vm)), format(4_000 * Self.mb))
        XCTAssertEqual(ScanDashboardViewModel.smallRowsTitle(1), "1 small item")
        XCTAssertEqual(ScanDashboardViewModel.smallRowsTitle(3), "3 small items")
    }

    func testRowTitlesNameTheOwnerAndKind() throws {
        let vm = loaded()

        XCTAssertEqual(ScanDashboardViewModel.rowTitle(try row(chromeCache, in: vm)), "Chrome · cache")
        XCTAssertEqual(ScanDashboardViewModel.rowTitle(try row(chromeSite, in: vm)), "Chrome · site data")
        XCTAssertEqual(ScanDashboardViewModel.rowTitle(try row(shopNext, in: vm)), "shop · .next")
        XCTAssertEqual(ScanDashboardViewModel.rowTitle(try row(npm, in: vm)), "npm · package cache")
        XCTAssertEqual(ScanDashboardViewModel.rowTitle(try row(small, in: vm)), "com.acme.small · cache")
    }

    func testHeldRowSubtitleCarriesTheReason() throws {
        let vm = loaded()
        markHot(smallHot, in: vm)
        let hot = try row(smallHot, in: vm)
        let reason = try XCTUnwrap(vm.holdReason(forFolderId: hot.id))

        XCTAssertEqual(vm.rowSubtitle(hot), FolderRollup.abbreviatePath(hot.record.folderPath) + " · " + reason)
        XCTAssertEqual(vm.rowSubtitle(try row(small, in: vm)), FolderRollup.abbreviatePath(try row(small, in: vm).record.folderPath))
    }

    func testXcodeRowsAreSeparateAndAnArchiveSaysItMayBeTheOnlyCopy() throws {
        let xcode = Self.home + "/Library/Developer/Xcode/"
        let hash = "-abcdefghijklmnopqrstuvwxyzab"
        let archive = xcode + "Archives/2026-01-01/Shop 01-01-26, 10.00.xcarchive"
        let (hot, cold) = (xcode + "DerivedData/Hot" + hash, xcode + "DerivedData/Cold" + hash)
        let vm = ScanDashboardViewModel()
        vm.applySnapshotResults(ScanReport(findings: [
            finding(.developerBuildArtifacts, .safe, hot, 300 * Self.mb),
            finding(.developerBuildArtifacts, .safe, cold, 200 * Self.mb),
            finding(.developerBuildArtifacts, .review, archive, 100 * Self.mb),
        ], summaries: []), owners: inputs)
        markHot(hot, in: vm)

        XCTAssertEqual(vm.cleanRows.map(\.record.folderPath).sorted(), [archive, cold, hot].sorted())
        XCTAssertEqual(ScanDashboardViewModel.rowTitle(try row(archive, in: vm)), "Xcode · app archive")
        XCTAssertTrue(vm.rowSubtitle(try row(archive, in: vm)).hasSuffix(" · May be your only copy of this build and its dSYMs"))
        XCTAssertEqual(ScanDashboardViewModel.rowTitle(try row(cold, in: vm)), "Xcode · build output")
        XCTAssertEqual(
            vm.cleanTotals(for: .quick), CleanupRouteTotals(permanent: .zero, trash: .init(count: 1, bytes: 200 * Self.mb)),
            "only the cold project: the hot one is held back and Quick Clean takes no Review item")
    }

    func testAFolderXcodeDidNotMakeSaysWhyAndIsNotCalledBuildOutput() throws {
        let notes = Self.home + "/Library/Developer/Xcode/DerivedData/my notes"
        let vm = ScanDashboardViewModel()
        vm.applySnapshotResults(
            ScanReport(findings: [finding(.developerBuildArtifacts, .review, notes, 100 * Self.mb)], summaries: []), owners: inputs)
        let row = try row(notes, in: vm)

        XCTAssertEqual(ScanDashboardViewModel.rowTitle(row), "Xcode · unknown folder")
        XCTAssertTrue(vm.rowSubtitle(row).hasSuffix(" · May be your own folder, not Xcode's"))
        XCTAssertEqual(try XCTUnwrap(vm.findingsToClean(for: .deep)).map(\.path), [])
        XCTAssertEqual(vm.heldOutOnlyCopyNotice, "1 possible only copy held back; tick and use Clean Selected.")
    }

    // MARK: - Clean sheet copy

    func testCleanSelectedWarnsAgainAboutEachTickedOnlyCopy() throws {
        let archive = Self.home + "/Library/Developer/Xcode/Archives/2026-01-01/Shop.xcarchive"
        let notes = Self.home + "/Library/Developer/Xcode/DerivedData/my notes"
        let vm = ScanDashboardViewModel()
        vm.applySnapshotResults(ScanReport(findings: [
            finding(.developerBuildArtifacts, .review, archive, 100 * Self.mb),
            finding(.developerBuildArtifacts, .review, notes, 100 * Self.mb),
            finding(.installerFiles, .review, installer, 30 * Self.mb),
        ], summaries: []), owners: inputs)
        XCTAssertTrue(vm.selectedOnlyCopies.isEmpty)

        for path in [archive, notes] { vm.toggleFolder(ScanDashboardViewModel.folderRow(try row(path, in: vm))) }

        XCTAssertEqual(CleanConfirmationSheet.InfoLine.onlyCopyLines(for: vm.selectedOnlyCopies).map(\.text), [
            "Shop.xcarchive: may be your only copy of this build and its dSYMs",
            "my notes: may be your own folder, not Xcode's",
        ])
        XCTAssertNil(vm.selectedReviewNotice, "both already have their own line")

        vm.toggleFolder(ScanDashboardViewModel.folderRow(try row(installer, in: vm)))
        XCTAssertEqual(vm.selectedReviewNotice, "1 Review item. Check it first.")
    }

    func testEverySheetListsWhatItTakesPerCategory() throws {
        let vm = loaded()
        markHot(smallHot, in: vm)
        vm.toggleFolder(ScanDashboardViewModel.folderRow(try row(npm, in: vm)))
        let expected: [(kind: PendingCleanup, groups: [CleanCategory])] = [
            (.quick, [.appCaches, .developerTools, .projects, .system]),
            (.deep, [.appCaches, .developerTools, .projects, .siteData, .oldVersions, .system]),
            (.selected, [.appCaches, .projects, .system]),
        ]
        for (kind, groups) in expected {
            let lines = vm.categoryTotals(for: kind)
            let totals = vm.cleanTotals(for: kind)
            XCTAssertEqual(lines.map(\.group), groups, "\(kind)")
            XCTAssertEqual(lines.reduce(0) { $0 + $1.part.count }, totals.count, "\(kind)")
            XCTAssertEqual(lines.reduce(Int64(0)) { $0 + $1.part.bytes }, totals.bytes, "\(kind)")
        }
        XCTAssertEqual(
            vm.categoryTotals(for: .deep).first { $0.group == .projects }?.part, .init(count: 2, bytes: 1_100 * Self.mb)
        )
    }

    func testOnlySiteDataWarnsAboutSignIn() {
        let notes = CleanCategory.allCases.map {
            CleanConfirmationSheet.CategoryLine(CategoryTotal(group: $0, part: .init(count: 1, bytes: 1))).note
        }
        XCTAssertEqual(notes.compactMap { $0 }, ["May sign you out."])
        XCTAssertNotNil(notes[CleanCategory.siteData.rawValue])
    }

    func testSheetsSaySelectedAndHideAZeroReviewCount() throws {
        let vm = loaded()
        let view = ScanDashboardView(viewModel: vm, volume: VolumeUsageModel(), exclusions: ExclusionListViewModel())
        XCTAssertEqual(view.selectedCleanConfig.subtitle, "6 items selected")
        XCTAssertEqual(view.deepCleanConfig.subtitle, "9 items, 3 Review")
        XCTAssertEqual(view.deepCleanConfig.infoLines.first?.text, "3 Review items. Check them first.")

        vm.applySnapshotResults(
            ScanReport(findings: [finding(.developerPackageCaches, .safe, npm, 5_000)], summaries: []), owners: inputs)
        XCTAssertEqual(view.deepCleanConfig.subtitle, "1 item")
        XCTAssertFalse(view.deepCleanConfig.infoLines.contains { $0.text.contains("Review") })
    }

    func testQuickAndDeepCleanCountTheUntickedItemsTheyTake() throws {
        let vm = loaded()
        markHot(smallHot, in: vm)
        XCTAssertNil(vm.untickedNotice(for: .quick), "a held-back row is not taken, so it is not counted")
        XCTAssertEqual(vm.untickedNotice(for: .deep), "Includes 3 unticked items.")

        vm.toggleFolder(ScanDashboardViewModel.folderRow(try row(npm, in: vm)))

        XCTAssertEqual(vm.untickedNotice(for: .quick), "Includes 1 unticked item.")
        XCTAssertEqual(vm.untickedNotice(for: .deep), "Includes 4 unticked items.")
        XCTAssertNil(vm.untickedNotice(for: .selected))
    }

    func testPossibleOnlyCopiesStayOutOfDeepCleanAndNeedTheirOwnTick() throws {
        let archive = Self.home + "/Library/Developer/Xcode/Archives/2026-01-01/Shop.xcarchive"
        let backup = Self.home + "/Library/Application Support/MobileSync/Backup/00008110-000A"
        let vm = ScanDashboardViewModel()
        vm.applySnapshotResults(ScanReport(findings: [
            finding(.developerBuildArtifacts, .review, archive, 100 * Self.mb),
            ScanFinding(category: .deviceBackups, riskLevel: .review, reason: "only", path: backup, sizeBytes: 50 * Self.mb,
                        lastUsed: nil, confidence: 1, annotations: [.onlyDeviceBackup]),
            finding(.installerFiles, .review, installer, 30 * Self.mb),
        ], summaries: []), owners: inputs)

        XCTAssertEqual(try XCTUnwrap(vm.findingsToClean(for: .deep)).map(\.path), [installer])
        XCTAssertEqual(vm.cleanTotals(for: .deep), CleanupRouteTotals(permanent: .zero, trash: .init(count: 1, bytes: 30 * Self.mb)))
        XCTAssertEqual(vm.reviewRiskCandidatesCount, 1)
        XCTAssertEqual(vm.heldOutOnlyCopyNotice, "2 possible only copies held back; tick and use Clean Selected.")
        XCTAssertEqual(vm.heldOutHotCount(includeReview: true), 0, "not counted as recent caches")
        XCTAssertEqual(vm.holdReason(forFolderId: try row(backup, in: vm).id), "May be your only copy")

        for path in [archive, backup] { vm.toggleFolder(ScanDashboardViewModel.folderRow(try row(path, in: vm))) }

        XCTAssertEqual(Set(try XCTUnwrap(vm.findingsToClean(for: .selected)).map(\.path)), [archive, backup])
        XCTAssertNil(vm.hotSelectionNotice, "an only copy is not a recent cache")
        XCTAssertEqual(try XCTUnwrap(vm.findingsToClean(for: .deep)).map(\.path), [installer])
    }

    func testAppOwnersGetTheirInstalledIconPath() throws {
        let vm = loaded()

        XCTAssertEqual(vm.appIconPath(for: try row(chromeCache, in: vm).owner), chromeApp.path)
        XCTAssertNil(vm.appIconPath(for: try row(npm, in: vm).owner))
        XCTAssertNil(vm.appIconPath(for: try row(shopNext, in: vm).owner))
    }

    func testIconCacheLoadsEachPathOnce() {
        var loads: [String] = []
        let cache = AppIconCache(loader: { path in
            loads.append(path)
            return NSImage(size: NSSize(width: 1, height: 1))
        })

        _ = cache.icon(forPath: "/a.app")
        _ = cache.icon(forPath: "/a.app")
        _ = cache.icon(forPath: "/b.app")

        XCTAssertEqual(loads, ["/a.app", "/b.app"])
        XCTAssertNotNil(cache.cachedIcon(forPath: "/a.app"))
        XCTAssertNil(cache.cachedIcon(forPath: "/c.app"))
    }

    func testHeroLineSaysHowMuchIsLeftToReview() throws {
        let vm = loaded()
        markHot(smallHot, in: vm)
        let format = ScanReportPresenter.formatBytes

        XCTAssertEqual(vm.foundCandidateStats.safeCount, 6)
        XCTAssertEqual(vm.heroReviewLine, "\(format(3_830 * Self.mb)) more to review")

        vm.toggleFolder(ScanDashboardViewModel.folderRow(try row(shopModules, in: vm)))
        XCTAssertEqual(vm.heroReviewLine, "\(format(3_030 * Self.mb)) more to review", "a ticked Review row is no longer left")

        vm.clearSelection()
        XCTAssertEqual(vm.heroReviewLine, "\(format(3_830 * Self.mb)) to review")
        XCTAssertEqual(vm.heroEmptyTitle, "Nothing selected")
    }

    func testHeroHasNoSecondLineWithoutReviewItems() {
        let vm = ScanDashboardViewModel()
        vm.applySnapshotResults(ScanReport(findings: [finding(.developerPackageCaches, .safe, npm, 5_000)], summaries: []), owners: inputs)
        XCTAssertNil(vm.heroReviewLine)

        vm.applySnapshotResults(ScanReport(findings: [], summaries: []), owners: inputs)
        XCTAssertNil(vm.heroReviewLine)
        XCTAssertEqual(vm.heroEmptyTitle, "Nothing to clean")
    }

    func testHeroNumberIsWhatTheCleanBarSelects() throws {
        let vm = loaded()
        vm.toggleFolder(ScanDashboardViewModel.folderRow(try row(npm, in: vm)))

        XCTAssertEqual(vm.selectedCandidatesBytes, vm.selection.selectedBytes)
        XCTAssertEqual(vm.selectedCandidatesBytes, (200 + 10 + 20 + 5 + 300) * Self.mb)
    }

    // MARK: - Helpers

    private func finding(_ category: ScanCategory, _ risk: RiskLevel, _ path: String, _ bytes: Int64) -> ScanFinding {
        ScanFinding(
            category: category, riskLevel: risk, reason: "test", path: path, sizeBytes: bytes,
            lastUsed: nil, confidence: 1
        )
    }
}
