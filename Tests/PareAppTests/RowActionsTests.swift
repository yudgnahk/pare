import XCTest
import PareCore
@testable import PareApp

/// What moved out of the old "Largest items" card into the category rows.
@MainActor
final class RowActionsTests: XCTestCase {
    private static let caches = "/nonexistent/pare-rows/Library/Caches"
    private let solo = caches + "/Solo"
    private let mixedOne = caches + "/Mixed/one"
    private let mixedTwo = caches + "/Mixed/two"
    private let hot = CacheActivityLabel(activity: .hot, newestEntryDate: Date())
    private let cold = CacheActivityLabel(activity: .cold, newestEntryDate: Date().addingTimeInterval(-45 * 86_400))

    private var findings: [ScanFinding] {
        [(solo, 100), (mixedOne, 10), (mixedTwo, 20)].map { path, bytes in
            ScanFinding(
                category: .userCaches, riskLevel: .safe, reason: "test", path: path,
                sizeBytes: Int64(bytes), lastUsed: nil, confidence: 0.9
            )
        }
    }

    private func loaded(
        labels: [String: CacheActivityLabel], store: ExclusionStore? = nil, findings custom: [ScanFinding]? = nil
    ) -> ScanDashboardViewModel {
        let vm = store.map { ScanDashboardViewModel(exclusionStore: $0) } ?? ScanDashboardViewModel()
        let report = custom ?? findings
        let summaries = Dictionary(grouping: report, by: \.category).map { category, members in
            ScanCategorySummary(
                category: category, reclaimableBytes: members.reduce(0) { $0 + $1.sizeBytes }, fileCount: members.count
            )
        }
        vm.applySnapshotResults(ScanReport(findings: report, summaries: summaries), cacheActivity: labels)
        return vm
    }

    private func temporaryStore() -> (store: ExclusionStore, dir: URL) {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pare-rows-\(UUID().uuidString)")
        return (ExclusionStore(fileURL: dir.appendingPathComponent("exclusions.json")), dir)
    }

    private func folderId(of path: String, in vm: ScanDashboardViewModel) throws -> String {
        let rows = vm.categoryFolderRows[.userCaches] ?? []
        return try XCTUnwrap(rows.first { path.hasPrefix($0.folderPath) }?.id, path)
    }

    // MARK: - Held members

    func testHeldMembersOfAPartlyHotRowTickOnlyFromThatRow() throws {
        let vm = loaded(labels: [mixedOne: hot])
        let mixed = try folderId(of: mixedOne, in: vm)
        XCTAssertFalse(vm.isSelected(path: mixedOne))
        XCTAssertEqual(vm.heldMemberCount(forFolderId: mixed), 1)

        vm.selectAllSafe()
        XCTAssertFalse(vm.isSelected(path: mixedOne), "bulk select must skip hot members")
        XCTAssertFalse(vm.findingsToClean(for: .selected)?.contains { $0.path == mixedOne } ?? true)

        vm.toggleHeldMembers(forFolderId: mixed)
        XCTAssertTrue(vm.isSelected(path: mixedOne))
        XCTAssertTrue(vm.areHeldMembersSelected(forFolderId: mixed))
        XCTAssertEqual(vm.selectedHotCount, 1)
        XCTAssertTrue(vm.findingsToClean(for: .selected)?.contains { $0.path == mixedOne } ?? false, "ticked from its own row")

        vm.toggleHeldMembers(forFolderId: mixed)
        XCTAssertFalse(vm.isSelected(path: mixedOne))
        XCTAssertFalse(vm.findingsToClean(for: .selected)?.contains { $0.path == mixedOne } ?? true)
    }

    func testFullyHotRowHasNoHeldMenuItsCheckboxDoesIt() throws {
        let vm = loaded(labels: [solo: hot])

        XCTAssertEqual(vm.heldMemberCount(forFolderId: try folderId(of: solo, in: vm)), 0)
    }

    // MARK: - Activity labels

    func testRowsShowTheirNewestLabelUnlessHeld() throws {
        let vm = loaded(labels: [solo: hot, mixedTwo: cold])

        XCTAssertNil(vm.activityText(forFolderId: try folderId(of: solo, in: vm)))
        XCTAssertEqual(vm.activityText(forFolderId: try folderId(of: mixedTwo, in: vm)), "Last written 45 days ago")
    }

    func testNewestLabelPrefersAKnownDate() {
        let unknown = CacheActivityLabel(activity: .cold, newestEntryDate: nil)

        XCTAssertEqual(ScanDashboardViewModel.newestLabel([unknown, cold]), cold)
        XCTAssertEqual(ScanDashboardViewModel.newestLabel([cold, hot]), hot)
        XCTAssertNil(ScanDashboardViewModel.newestLabel([]))
    }

    // MARK: - Exclude from Scans

    func testExcludingAFolderRowDropsEveryFindingUnderIt() throws {
        let (store, dir) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let vm = loaded(labels: [:], store: store)
        let mixedFolder = try XCTUnwrap(vm.categoryFolderRows[.userCaches]?.first { mixedOne.hasPrefix($0.folderPath) })

        vm.excludeRow(folderId: mixedFolder.id)

        let saved = try store.load()
        XCTAssertEqual(Set(saved.entries.map(\.path)), [mixedOne, mixedTwo], "only the row's findings, never its folder")
        XCTAssertTrue(saved.isExcluded(mixedTwo))
        XCTAssertEqual(vm.latestFindingsSnapshot.map(\.path), [solo])
        XCTAssertEqual(vm.totalReclaimableBytes, 100)
        XCTAssertEqual(vm.summaries.first?.fileCount, 1)
        XCTAssertEqual(vm.selectedCandidatesBytes, 100)
    }

    /// A file where the folder should be, so nothing can be written there.
    func testAFailedExclusionKeepsTheRowAndSaysSo() throws {
        let (store, dir) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("not a folder".utf8).write(to: dir)
        let vm = loaded(labels: [:], store: store)
        var reasons: [String] = []
        vm.onExclusionFailed = { reasons.append($0) }

        vm.exclude(path: solo)

        XCTAssertEqual(reasons.count, 1)
        XCTAssertFalse(reasons.contains(""))
        XCTAssertEqual(Set(vm.latestFindingsSnapshot.map(\.path)), [solo, mixedOne, mixedTwo])
        XCTAssertEqual(vm.totalReclaimableBytes, 130)
    }

    func testExclusionsSheetKeepsItsRowsWhenTheListCannotBeReadOrChanged() throws {
        let (store, dir) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        try store.addEntries([ExclusionEntry(path: solo)])
        let sheet = ExclusionListViewModel(store: store)
        let entry = try XCTUnwrap(sheet.entries.first)
        try Data("{ not json".utf8).write(to: dir.appendingPathComponent("exclusions.json"))

        sheet.remove(id: entry.id)
        XCTAssertNotNil(sheet.errorMessage)
        XCTAssertEqual(sheet.entries.map(\.path), [solo])

        sheet.load()
        XCTAssertNotNil(sheet.errorMessage)
        XCTAssertEqual(sheet.entries.map(\.path), [solo])
    }

    // MARK: - Add Folder…

    private func finding(_ path: String, _ bytes: Int64, risk: RiskLevel = .safe) -> ScanFinding {
        ScanFinding(
            category: .userCaches, riskLevel: risk, reason: "test", path: path,
            sizeBytes: bytes, lastUsed: nil, confidence: 0.9
        )
    }

    func testAnAddedFolderLeavesTheResultsAtOnce() throws {
        let (store, dir) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let vm = loaded(labels: [:], store: store)
        let sheet = ExclusionListViewModel(store: store, onAdded: { vm.applyExclusions(of: $0) })

        sheet.add(folder: URL(fileURLWithPath: Self.caches + "/Mixed"))

        XCTAssertNil(sheet.errorMessage)
        XCTAssertEqual(sheet.entries.map(\.path), [Self.caches + "/Mixed"])
        XCTAssertTrue(try store.load().isExcluded(mixedOne))
        XCTAssertEqual(vm.latestFindingsSnapshot.map(\.path), [solo])
        XCTAssertEqual(vm.totalReclaimableBytes, 100)
        XCTAssertEqual(vm.selectedCandidatesBytes, 100)
    }

    func testAnUnsavedFolderSaysSoAndKeepsTheRows() throws {
        let (store, dir) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("not a folder".utf8).write(to: dir)
        let vm = loaded(labels: [:], store: store)
        let sheet = ExclusionListViewModel(store: store, onAdded: { vm.applyExclusions(of: $0) })

        sheet.add(folder: URL(fileURLWithPath: Self.caches))

        XCTAssertTrue(try XCTUnwrap(sheet.errorMessage).hasPrefix("Not saved: "))
        XCTAssertTrue(sheet.entries.isEmpty)
        XCTAssertEqual(vm.totalReclaimableBytes, 130)
    }

    /// The scanner reads the list when it starts, so its results can still hold the folder.
    func testAFolderAddedDuringAScanIsLeftOutOfItsResults() {
        let vm = loaded(labels: [:])
        vm.applySnapshotScanning(step: 1, completed: 1, total: 2, title: "")

        vm.applyExclusions(of: [solo])
        XCTAssertEqual(Set(vm.latestFindingsSnapshot.map(\.path)), [mixedOne, mixedTwo])

        vm.applySnapshotResults(ScanReport(findings: findings, summaries: []))
        XCTAssertEqual(Set(vm.latestFindingsSnapshot.map(\.path)), [mixedOne, mixedTwo])
    }

    /// Cleanup refuses a folder that holds an excluded path; a size-only row is never cleaned, so it stays.
    func testRowsHoldingAnExcludedFolderGoLikeInAScan() {
        let folder = "/private/var/folders/xy/T"
        let rows = [
            finding(folder, 1), finding(folder + "/pare/a", 2), finding(folder + "/pare-old", 3),
            finding("/private/var/folders", 4, risk: .advanced),
        ]
        let cases: [(excluded: String, held: [String])] = [
            (folder + "/pare", [folder, folder + "/pare/a"]),
            ("/var/folders/xy/T/PARE", [folder, folder + "/pare/a"]),
            ("/", rows.map(\.path)),
            ("/private/var/folders/zz", []),
        ]
        for (excluded, held) in cases {
            XCTAssertEqual(ScanDashboardViewModel.findings(rows, heldBy: [excluded]).map(\.path), held, excluded)
        }
    }

    func testALinkedFolderIsExcludedByItsRealPathToo() throws {
        let (store, dir) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let real = dir.appendingPathComponent("real"), link = dir.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        ExclusionListViewModel(store: store).add(folder: link)

        let saved = try store.load()
        XCTAssertTrue(saved.isExcluded(link.path))
        XCTAssertTrue(saved.isExcluded(ScanPolicy.canonicalPathURL(real).path))
    }

    /// Trap: a file finding rolls up to its parent, so excluding the row's folder would hide all of `~/Downloads`.
    func testExcludingARolledUpRowWritesTheFindingNotItsParentFolder() throws {
        let (store, dir) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let downloads = "/nonexistent/pare-rows/Downloads"
        let installer = ScanFinding(
            category: .installerFiles, riskLevel: .safe, reason: "test", path: downloads + "/Setup.dmg",
            sizeBytes: 500, lastUsed: nil, confidence: 0.9
        )
        let vm = loaded(labels: [:], store: store, findings: [installer])
        let row = try XCTUnwrap(vm.categoryFolderRows[.installerFiles]?.first)
        XCTAssertEqual(row.folderPath, downloads, "fixture must exercise the parent roll-up")

        vm.excludeRow(folderId: row.id)

        let saved = try store.load()
        XCTAssertEqual(saved.entries.map(\.path), [installer.path])
        XCTAssertFalse(saved.isExcluded(downloads))
        XCTAssertFalse(saved.isExcluded(downloads + "/Other.pdf"))
        XCTAssertTrue(vm.latestFindingsSnapshot.isEmpty)
    }

    // MARK: - Expansion

    func testCategoriesStartCollapsedAndKeepTheUsersChoice() {
        let vm = loaded(labels: [:])
        XCTAssertTrue(CleanCategory.allCases.allSatisfy { !vm.isCleanExpanded($0) })

        vm.toggleCleanExpanded(.appCaches)
        vm.applySnapshotResults(ScanReport(findings: findings, summaries: []))

        XCTAssertTrue(vm.isCleanExpanded(.appCaches))
    }
}
