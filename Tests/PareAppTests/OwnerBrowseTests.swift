import AppKit
import XCTest
import PareCore
@testable import PareApp

/// Owner data (groups, labels) is another view of the same folder rows: it must never change what is selected or cleaned.
@MainActor
final class OwnerBrowseTests: XCTestCase {

    private static let home = "/nonexistent/pare-owner/home"
    private let chromeCache = home + "/Library/Caches/Google/Chrome/Default/Cache/f1"
    private let chromeStorage = home + "/Library/Application Support/Google/Chrome/Default/Local Storage/x"
    private let npmA = home + "/.npm/_cacache/a"
    private let npmB = home + "/.npm/_cacache/b"
    private let shopNext = home + "/Code/shop/.next"
    private let shopModules = home + "/Code/shop/node_modules"
    private let crashLog = home + "/Library/Logs/DiagnosticReports/r.ips"
    private let partialApp = home + "/Library/Caches/com.acme.W/blob"
    private let installer = home + "/Downloads/Setup.dmg"
    private let goModules = home + "/go/pkg/mod/x"
    private let swap = "/private/var/vm"

    private var findings: [ScanFinding] {
        [
            finding(.browserCaches, .safe, chromeCache, 100),
            finding(.browserCaches, .review, chromeStorage, 40),
            finding(.developerPackageCaches, .safe, npmA, 200),
            finding(.developerPackageCaches, .safe, npmB, 50),
            finding(.projectArtifacts, .safe, shopNext, 300),
            finding(.projectArtifacts, .review, shopModules, 500),
            finding(.logsAndCrashReports, .safe, crashLog, 10),
            finding(.userCaches, .safe, partialApp, 60, complete: false),
            finding(.installerFiles, .review, installer, 70),
            finding(.developerPackageCaches, .advanced, goModules, 777),
            ScanFinding(
                category: .diagnostics, riskLevel: .advanced, reason: "swap", path: swap, sizeBytes: 999,
                lastUsed: nil, confidence: 1, annotations: [.explainOnly(action: "Restart")]
            ),
        ]
    }

    private var report: ScanReport {
        let grouped = Dictionary(grouping: findings, by: \.category)
        let summaries = grouped.map { category, items in
            ScanCategorySummary(
                category: category,
                reclaimableBytes: items.filter { $0.riskLevel != .advanced }.reduce(0) { $0 + $1.sizeBytes },
                fileCount: items.count
            )
        }
        return ScanReport(findings: findings, summaries: summaries)
    }

    private var inputs: OwnerInputs {
        OwnerInputs(
            homeDirectory: URL(fileURLWithPath: Self.home),
            installedApps: InstalledAppIndex(namesByBundleID: ["com.acme.w": "W"]),
            registeredRoots: [URL(fileURLWithPath: Self.home + "/Code")],
            probe: SnapshotFixtures.FixtureProjectProbe(gitRoots: [Self.home + "/Code/shop"], markerRoots: [])
        )
    }

    private func loaded() -> ScanDashboardViewModel {
        let vm = ScanDashboardViewModel()
        vm.applySnapshotResults(report, owners: inputs)
        return vm
    }

    private func group(_ key: String, in vm: ScanDashboardViewModel) throws -> OwnerGroup {
        try XCTUnwrap(vm.ownerSections.flatMap(\.groups).first { $0.owner.key == key }, key)
    }

    func testPostScanSelectionIsEverySafeFolder() {
        let expected = FolderRollup.buildAggregate(from: findings).safeFolderIds
        let vm = loaded()
        let ownerSafe = vm.ownerSections.flatMap(\.groups).reduce(into: Set<String>()) { $0.formUnion($1.safeFolderIds) }

        XCTAssertEqual(vm.selection.selectedFolderIds, expected)
        XCTAssertEqual(ownerSafe, expected)
    }

    // MARK: - Group contents

    func testEveryReclaimableFolderIsInExactlyOneGroup() {
        let vm = loaded()
        let aggregate = FolderRollup.buildAggregate(from: findings)
        let ids = vm.ownerSections.flatMap(\.groups).flatMap(\.folderIds)

        XCTAssertEqual(ids.count, Set(ids).count)
        XCTAssertEqual(Set(ids), Set(aggregate.recordsByFolderId.keys))
    }

    func testHiddenRowsAreCountedSelectedAndTotalled() throws {
        let many = (1...60).map { finding(.projectArtifacts, .safe, Self.home + "/Code/shop/pkg\($0)/dist", Int64($0)) }
        let vm = ScanDashboardViewModel()
        vm.applySnapshotResults(ScanReport(findings: many, summaries: []), owners: inputs)
        let shop = try group("project:" + Self.home + "/Code/shop", in: vm)
        vm.clearSelection()

        XCTAssertEqual(shop.rows.count, OwnerGrouping.defaultMaxRowsPerGroup)
        XCTAssertEqual(shop.hiddenRowCount, 10)
        XCTAssertEqual(shop.folderIds.count, 60)
        XCTAssertEqual(shop.totalBytes, (1...60).reduce(Int64(0)) { $0 + Int64($1) })

        vm.selectAllSafe()
        XCTAssertEqual(vm.selectedCandidatesCount, 60)
        XCTAssertTrue(vm.isSelected(path: Self.home + "/Code/shop/pkg1/dist"))
    }

    func testPartialSizeShowsAsAtLeast() throws {
        let vm = loaded()
        let app = try group("app:com.acme.w", in: vm)

        XCTAssertEqual(app.owner.displayName, "W")
        XCTAssertTrue(app.hasPartialSize)
        let section = try XCTUnwrap(vm.cleanSections.first { $0.group == .appCaches })
        XCTAssertTrue(section.hasPartialSize)
        XCTAssertTrue(vm.cleanSizeText(section).contains("≥ "))
    }

    func testExplainOnlyAndAdvancedFindingsAreInNoGroupOrTotal() {
        let vm = loaded()
        let groups = vm.ownerSections.flatMap(\.groups)
        let paths = groups.flatMap(\.rows).map(\.row.folderPath)
        let reclaimable = findings.filter { $0.riskLevel != .advanced }.reduce(Int64(0)) { $0 + $1.sizeBytes }

        XCTAssertFalse(paths.contains { $0.hasPrefix(swap) || $0.hasPrefix(Self.home + "/go") })
        XCTAssertEqual(vm.ownerSections.reduce(Int64(0)) { $0 + $1.totalBytes }, reclaimable)
    }

    func testSectionsFollowTheOwnerOrder() {
        let vm = loaded()

        XCTAssertEqual(vm.ownerSections.map(\.kind), [.app, .project, .tool, .macOS, .other])
    }

    func testProjectRowsAreLabelledRelativeToTheProject() throws {
        let vm = loaded()
        let shop = try group("project:" + Self.home + "/Code/shop", in: vm)

        XCTAssertEqual(Set(shop.rows.map(\.label)), [".next", "node_modules"])
        XCTAssertNil(vm.projectActivityText(for: shop.owner))
    }

    func testCategoryToolGroupsUseOwnerNames() {
        let vm = loaded()

        XCTAssertEqual(vm.toolGroups(for: .projectArtifacts).map(\.toolName), ["shop"])
        XCTAssertEqual(vm.toolGroups(for: .browserCaches).map(\.toolName), ["Chrome"])
    }

    // MARK: - Exclusion

    /// `exclude(path:)` runs this rebuild; called directly so the test never writes the real exclusion list.
    func testExclusionRebuildReplaysResolvedOwners() throws {
        let base = FolderRollup.buildAggregate(from: findings)
        let first = ScanDashboardViewModel.ownerResults(
            aggregate: base, findings: findings,
            resolver: ScanDashboardViewModel.ownerResolver(for: base, inputs: inputs)
        )
        let remaining = findings.filter { $0.path != shopModules }

        let rebuilt = ScanDashboardViewModel.ownerResults(
            aggregate: FolderRollup.buildAggregate(from: remaining), findings: remaining,
            resolver: CachedOwnerResolver(owners: first.ownerByFolderPath)
        )

        let groups = rebuilt.sections.flatMap(\.groups)
        let shop = try XCTUnwrap(groups.first { $0.owner.key == "project:" + Self.home + "/Code/shop" })
        XCTAssertEqual(shop.rows.map(\.row.folderPath), [shopNext])
        XCTAssertTrue(groups.contains { $0.owner.displayName == "W" })
    }

    // MARK: - Installed-app wait

    func testInstalledAppsWaitGivesUpAtItsLimit() async {
        let box = TimeBoxedValue<InstalledAppIndex>()
        let started = Date()

        let value = await box.value(waitingAtMost: 0.05)

        XCTAssertNil(value)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testInstalledAppsWaitReturnsAValueThatArrives() async {
        let box = TimeBoxedValue<Int>()
        Task.detached { box.fulfill(7) }

        let value = await box.value(waitingAtMost: 5)

        XCTAssertEqual(value, 7)
    }

    func testInstalledAppsAlreadyLoadedAreReturnedAtOnce() async {
        let box = TimeBoxedValue<Int>()
        box.fulfill(3)

        let value = await box.value(waitingAtMost: 0)

        XCTAssertEqual(value, 3)
    }

    // MARK: - Chip folding

    private static let mb: Int64 = 1_000_000

    /// Chrome 3 GB, Projects 800 MB and Dev tools 650 MB are big; macOS, W and the unknown installer fold.
    private func loadedWithBigOwners() -> ScanDashboardViewModel {
        let sizes: [String: Int64] = [
            chromeCache: 2_000, chromeStorage: 1_000, npmA: 600, npmB: 50, shopNext: 300, shopModules: 500,
            crashLog: 40, partialApp: 60, installer: 70,
        ]
        let scaled = findings.map { item in
            sizes[item.path].map { finding(item.category, item.riskLevel, item.path, $0 * Self.mb) } ?? item
        }
        let vm = ScanDashboardViewModel()
        vm.applySnapshotResults(ScanReport(findings: scaled, summaries: []), owners: inputs)
        return vm
    }

    private func shownRows(_ vm: ScanDashboardViewModel) -> [CleanRow] {
        vm.cleanSections.flatMap { $0.rows + $0.smallRows }
    }

    private func rows(_ vm: ScanDashboardViewModel, ofChip id: String) -> [CleanRow] {
        vm.cleanRows.filter { ScanDashboardViewModel.chipId(for: $0.owner) == id }
    }

    func testBigOwnersGetChipsAndTheRestIsOther() throws {
        let vm = loadedWithBigOwners()
        let other = try XCTUnwrap(vm.otherChip)

        XCTAssertTrue(vm.showsOwnerChips)
        XCTAssertEqual(vm.chips.map(\.title), ["Chrome", "Projects", "Dev tools"])
        XCTAssertEqual(vm.chips.map(\.bytes), [3_000, 800, 650].map { $0 * Self.mb })
        XCTAssertEqual(other.id, ScanDashboardViewModel.otherChipId)
        XCTAssertEqual(other.title, "Other")
        XCTAssertEqual(other.bytes, 170 * Self.mb)
        XCTAssertEqual(vm.chips.reduce(other.bytes) { $0 + $1.bytes }, vm.allChipBytes)
        XCTAssertFalse(vm.ownerChips.contains { $0.id == ScanDashboardViewModel.otherChipId }, "no owner key may equal the chip id")
        XCTAssertTrue(vm.chipFolding.foldedIds.contains(FolderOwner.other.key))
    }

    func testOtherFilterListsEveryFoldedOwnersRows() throws {
        let vm = loadedWithBigOwners()

        vm.setOwnerFilter(ScanDashboardViewModel.otherChipId)

        XCTAssertEqual(vm.ownerFilter, ScanDashboardViewModel.otherChipId)
        XCTAssertEqual(Set(shownRows(vm).map(\.owner.displayName)), ["macOS", "W", "Other"])
        XCTAssertEqual(shownRows(vm).reduce(Int64(0)) { $0 + $1.record.bytes }, 170 * Self.mb)
    }

    func testEveryRowIsUnderExactlyOneChip() {
        let vm = loadedWithBigOwners()
        var seen: [String] = []

        for id in vm.chips.map(\.id) + [ScanDashboardViewModel.otherChipId] {
            vm.setOwnerFilter(id)
            seen += shownRows(vm).map(\.id)
        }

        XCTAssertEqual(seen.count, Set(seen).count)
        XCTAssertEqual(Set(seen), Set(vm.cleanRows.map(\.id)))
    }

    func testAFoldedOwnersIdSelectsOther() {
        let vm = loadedWithBigOwners()

        vm.setOwnerFilter(FolderOwner.other.key)
        XCTAssertEqual(vm.ownerFilter, ScanDashboardViewModel.otherChipId)

        vm.setOwnerFilter("app:not-here")
        XCTAssertNil(vm.ownerFilter)
    }

    func testOtherFilterKeepsTicksAndCountsWhatItHides() {
        let vm = loadedWithBigOwners()
        let before = vm.selection
        let total = vm.selectedCandidatesCount

        vm.setOwnerFilter(ScanDashboardViewModel.otherChipId)

        let visible = Set(shownRows(vm).map(\.id))
        let shownTicked = vm.selection.selectedPart(inFolders: visible).count
        XCTAssertEqual(vm.selection.selectedFolderIds, before.selectedFolderIds)
        XCTAssertEqual(vm.selection.selectedPaths, before.selectedPaths)
        XCTAssertEqual(vm.selectedCandidatesCount, total)
        XCTAssertGreaterThan(shownTicked, 0)
        XCTAssertEqual(vm.hiddenSelectedCount, total - shownTicked)
        XCTAssertEqual(vm.selectionTitle, "\(total) selected")
        XCTAssertEqual(vm.outsideFilterNote?.title, "\(total - shownTicked) outside Other")
    }

    func testAnActiveFilterThatFoldsMovesToOther() {
        let vm = loadedWithBigOwners()
        let tools = ScanDashboardViewModel.toolsChipId
        vm.setOwnerFilter(tools)
        XCTAssertEqual(vm.ownerFilter, tools)

        // What an exclusion of the npm cache leaves: size-only Go keeps the owner alive at 0 bytes.
        vm.applyCleanRows(vm.cleanRows.filter { $0.owner.kind != .tool || $0.group == .sizeOnly })

        XCTAssertFalse(rows(vm, ofChip: tools).isEmpty)
        XCTAssertEqual(vm.ownerFilter, ScanDashboardViewModel.otherChipId)
        XCTAssertEqual(vm.chips.map(\.title), ["Chrome", "Projects"])
        XCTAssertTrue(shownRows(vm).contains { $0.owner.kind == .tool })
    }

    func testAnActiveFilterWithNoRowsLeftMovesToAll() {
        let vm = loadedWithBigOwners()
        vm.setOwnerFilter("app:chrome")
        XCTAssertEqual(vm.ownerFilter, "app:chrome")

        vm.applyCleanRows(vm.cleanRows.filter { $0.owner.key != "app:chrome" })

        XCTAssertNil(vm.ownerFilter)
        XCTAssertEqual(shownRows(vm).count, vm.cleanRows.count)
    }

    func testNoBigOwnerHidesTheBarAndDropsTheFilter() {
        let vm = loadedWithBigOwners()
        vm.setOwnerFilter(ScanDashboardViewModel.otherChipId)

        vm.applyCleanRows(vm.cleanRows.filter { vm.chipFolding.foldedIds.contains(ScanDashboardViewModel.chipId(for: $0.owner)) })

        XCTAssertFalse(vm.showsOwnerChips)
        XCTAssertEqual(vm.chips, [])
        XCTAssertNil(vm.otherChip)
        XCTAssertNil(vm.ownerFilter, "a hidden bar must not keep filtering")
        XCTAssertEqual(shownRows(vm).count, vm.cleanRows.count)
        vm.setOwnerFilter(ScanDashboardViewModel.otherChipId)
        XCTAssertNil(vm.ownerFilter)
    }

    func testTinyOwnersShowNoBar() {
        let vm = loaded()

        XCTAssertFalse(vm.showsOwnerChips)
        vm.setOwnerFilter(ScanDashboardViewModel.projectsChipId)
        XCTAssertNil(vm.ownerFilter)
    }

    func testOtherChipSaysWhatItHolds() {
        let mb = Self.mb
        func fold(_ totals: [OwnerChipTotal]) -> OwnerChipFolding { OwnerChipFolding.fold(totals) }
        let big = OwnerChipTotal(id: "big", title: "Big", bytes: 22_000 * mb)
        let small = (1...3).map { OwnerChipTotal(id: "s\($0)", title: "Small \($0)", bytes: Int64($0) * 10 * mb) }
        let unknown = OwnerChipTotal(id: FolderOwner.other.key, title: "Other", bytes: 5 * mb, isUnknownOwner: true)
        let capped = (1...6).map { OwnerChipTotal(id: "c\($0)", title: "C\($0)", bytes: Int64($0) * 1_000 * mb) }
        let cases: [(totals: [OwnerChipTotal], help: String, spoken: String)] = [
            ([big, unknown], "Folders with no known owner", "unknown folders"),
            ([big, small[0]], "Small 1 only", "1 app"),
            ([big, small[0], unknown], "Small 1, and folders with no known owner", "1 app and unknown folders"),
            ([big] + small, "3 apps under LINE each", "3 apps"),
            ([big] + small + [unknown], "3 apps under LINE each, and folders with no known owner", "3 apps and unknown folders"),
            (capped + [small[0]], "2 apps up to \(ScanReportPresenter.formatBytes(1_000 * mb)) each", "2 apps"),
        ]
        for testCase in cases {
            let folding = fold(testCase.totals)
            let help = testCase.help.replacingOccurrences(of: "LINE", with: ScanReportPresenter.formatBytes(folding.lineBytes))
            XCTAssertEqual(ScanDashboardViewModel.otherChipHelp(folding), help)
            XCTAssertEqual(ScanDashboardViewModel.otherChipContents(folding), testCase.spoken)
        }
    }

    // MARK: - Copy and symbols

    func testChipsAndOwnerSymbolsResolve() {
        XCTAssertEqual(CategoryStyle.kindLabel(for: .developerPackageCaches, risk: .safe), "package cache")
        XCTAssertEqual(CategoryStyle.kindLabel(for: .browserCaches, risk: .review), "site data")
        let owners: [FolderOwner] = [
            .macOS, .other, .project(ProjectRef(root: "/r/a", name: "a")),
            FolderOwner(kind: .tool, key: "tool:homebrew", displayName: "Homebrew"),
            FolderOwner(kind: .tool, key: "tool:new", displayName: "NewTool"),
        ]
        for name in owners.map(OwnerIcon.symbol(for:)) + ["Projects", "Developer tools"].map(OwnerIcon.symbol(forName:)) {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
        }
        XCTAssertEqual(OwnerIconView.help(for: .macOS), "Owned by macOS")
        XCTAssertEqual(OwnerIconView.help(for: .other), "Owner unknown")
    }

    // MARK: - Helpers

    private func finding(
        _ category: ScanCategory, _ risk: RiskLevel, _ path: String, _ bytes: Int64, complete: Bool = true
    ) -> ScanFinding {
        ScanFinding(
            category: category, riskLevel: risk, reason: "test", path: path, sizeBytes: bytes,
            lastUsed: nil, confidence: 1, isSizeComplete: complete
        )
    }
}
