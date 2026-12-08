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
        labels: [String: CacheActivityLabel], store: ExclusionStore? = nil
    ) -> ScanDashboardViewModel {
        let vm = store.map { ScanDashboardViewModel(exclusionStore: $0) } ?? ScanDashboardViewModel()
        let summary = ScanCategorySummary(category: .userCaches, reclaimableBytes: 130, fileCount: 3)
        vm.applySnapshotResults(ScanReport(findings: findings, summaries: [summary]), cacheActivity: labels)
        return vm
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
        XCTAssertFalse(vm.findingsToClean(for: .quick)?.contains { $0.path == mixedOne } ?? true)

        vm.toggleHeldMembers(forFolderId: mixed)
        XCTAssertTrue(vm.isSelected(path: mixedOne))
        XCTAssertTrue(vm.areHeldMembersSelected(forFolderId: mixed))
        XCTAssertEqual(vm.selectedHotCount, 1)
        XCTAssertFalse(vm.findingsToClean(for: .quick)?.contains { $0.path == mixedOne } ?? true)

        vm.toggleHeldMembers(forFolderId: mixed)
        XCTAssertFalse(vm.isSelected(path: mixedOne))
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
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pare-rows-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ExclusionStore(fileURL: dir.appendingPathComponent("exclusions.json"))
        let vm = loaded(labels: [:], store: store)
        let mixedFolder = try XCTUnwrap(vm.categoryFolderRows[.userCaches]?.first { mixedOne.hasPrefix($0.folderPath) })

        vm.exclude(path: mixedFolder.folderPath)

        XCTAssertTrue(try store.load().isExcluded(mixedTwo))
        XCTAssertEqual(vm.latestFindingsSnapshot.map(\.path), [solo])
        XCTAssertEqual(vm.totalReclaimableBytes, 100)
        XCTAssertEqual(vm.summaries.first?.fileCount, 1)
        XCTAssertEqual(vm.selectedCandidatesBytes, 100)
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
