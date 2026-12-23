import XCTest
import PareCore
@testable import PareApp

final class CleanupRouteTotalsTests: XCTestCase {

    private let router = CleanupRouter(homeDirectory: URL(fileURLWithPath: "/Users/pare-test"))

    private func finding(
        _ path: String, _ bytes: Int64, _ category: ScanCategory = .developerPackageCaches, isSizeComplete: Bool = true
    ) -> ScanFinding {
        ScanFinding(category: category, riskLevel: .safe, reason: "test", path: "/Users/pare-test/" + path,
                    sizeBytes: bytes, lastUsed: nil, confidence: 1, isSizeComplete: isSizeComplete)
    }

    private var cache: ScanFinding { finding(".npm/_cacache", 100) }
    private var unknown: ScanFinding { finding("Library/Caches/com.example.app", 30, .userCaches) }

    func testAllPermanent() {
        let totals = router.totals(for: [cache, finding(".gradle/caches", 5)])

        XCTAssertEqual(totals.kind, .permanentOnly)
        XCTAssertEqual(totals.permanent, .init(count: 2, bytes: 105))
        XCTAssertNil(totals.movesToTrashLine)
    }

    func testAllTrash() {
        let totals = router.totals(for: [unknown])

        XCTAssertEqual(totals.kind, .trashOnly)
        XCTAssertEqual(totals.trash, .init(count: 1, bytes: 30))
        XCTAssertNil(totals.freesNowLine)
    }

    func testMixed() {
        let totals = router.totals(for: [cache, unknown])

        XCTAssertEqual(totals, .init(permanent: .init(count: 1, bytes: 100), trash: .init(count: 1, bytes: 30)))
        XCTAssertEqual(totals.kind, .mixed)
        XCTAssertNotNil(totals.freesNowLine)
        XCTAssertNotNil(totals.movesToTrashLine)
    }

    func testEmpty() {
        let totals = router.totals(for: [])

        XCTAssertEqual(totals.kind, .empty)
        XCTAssertNil(totals.freesNowLine)
        XCTAssertNil(totals.movesToTrashLine)
    }

    /// Zero measured bytes must not hide a delete that can't be undone.
    func testUnsizedPermanentItemIsStillAnnounced() {
        let totals = router.totals(for: [finding(".npm/_cacache", 0, isSizeComplete: false)])

        XCTAssertEqual(totals.kind, .permanentOnly)
        XCTAssertNotNil(totals.freesNowLine)
    }

    func testSwitchedOffRoutesEverythingToTrash() {
        let off = CleanupRouter(deletesCachesPermanently: false, homeDirectory: router.homeDirectory)

        XCTAssertEqual(off.totals(for: [cache, unknown]).kind, .trashOnly)
    }

    /// The action bar's cached split and the sheet's totals must agree with the router, hot rows included.
    @MainActor
    func testDashboardTotalsFollowTheSelection() {
        let vm = ScanDashboardViewModel(cleanup: CleanupCoordinator(router: router))
        let findings = [cache, unknown]
        vm.applySnapshotResults(ScanReport(findings: findings, summaries: []))

        XCTAssertEqual(vm.selectedTotals, router.totals(for: findings))
        XCTAssertEqual(vm.cleanTotals(for: .selected), vm.selectedTotals)
        XCTAssertEqual(vm.cleanTotals(for: .quick), vm.selectedTotals)

        let hot = CacheActivityLabel(activity: .hot, newestEntryDate: Date())
        vm.applyCacheActivity([cache.path: hot], generation: vm.currentScanGeneration)

        XCTAssertEqual(vm.selectedTotals, router.totals(for: [unknown]))
        XCTAssertEqual(vm.cleanTotals(for: .quick), vm.selectedTotals)
    }
}
