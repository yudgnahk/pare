import Combine
import XCTest
import PareCore
@testable import PareApp

@MainActor
final class CleanupUndoTests: XCTestCase {

    private var fixture: HermeticCleanupFixture!

    override func setUp() async throws {
        fixture = try HermeticCleanupFixture(name: "CleanupUndoTests")
    }

    override func tearDown() async throws {
        fixture.remove()
    }

    private func finding(_ url: URL, _ category: ScanCategory = .userCaches) -> ScanFinding {
        ScanFinding(category: category, riskLevel: .safe, reason: "Test", path: url.path,
                    sizeBytes: 4, lastUsed: nil, confidence: 1)
    }

    private func undo(_ coordinator: CleanupCoordinator) async {
        coordinator.undoLastCleanup()
        let finished = expectation(description: "undo finished")
        let subscription = coordinator.$state
            .first { if case .undone = $0 { return true } else { return false } }
            .sink { _ in finished.fulfill() }
        await fulfillment(of: [finished], timeout: 10)
        subscription.cancel()
    }

    func testUndoIsHiddenWhenEverythingWasDeletedForGood() async throws {
        let cache = try fixture.makePermanentCache()
        let coordinator = fixture.makeRoutedCoordinator()

        coordinator.confirm(.quick, findings: [finding(cache, .developerPackageCaches)])
        await waitForCleanupToFinish(coordinator)

        XCTAssertEqual(coordinator.lastOutcome?.totals.kind, .permanentOnly)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertFalse(coordinator.canUndo)
    }

    func testUndoOfAMixedBatchCountsOnlyTheTrashItems() async throws {
        let cache = try fixture.makePermanentCache()
        let file = try fixture.makeFile(named: "trashed.bin")
        let coordinator = fixture.makeRoutedCoordinator()

        coordinator.confirm(.selected, findings: [finding(cache, .developerPackageCaches), finding(file)])
        await waitForCleanupToFinish(coordinator)
        XCTAssertEqual(coordinator.lastOutcome?.totals.kind, .mixed)
        XCTAssertTrue(coordinator.canUndo)

        await undo(coordinator)

        XCTAssertEqual(coordinator.state, .undone(restoredCount: 1, failedCount: 0))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(coordinator.canUndo)
    }

    func testSecondUndoRetriesOnlyWhatFailed() async throws {
        let files = try ["kept.bin", "emptied.bin"].map { try fixture.makeFile(named: $0) }
        let coordinator = fixture.makeRoutedCoordinator()
        coordinator.confirm(.selected, findings: files.map { finding($0) })
        await waitForCleanupToFinish(coordinator)
        let emptied = try XCTUnwrap(
            coordinator.lastResult?.succeeded.first { $0.originalPath == files[1].path }?.trashedPath
        )
        try FileManager.default.removeItem(atPath: emptied)

        await undo(coordinator)
        XCTAssertEqual(coordinator.state, .undone(restoredCount: 1, failedCount: 1))
        XCTAssertTrue(coordinator.canUndo)

        await undo(coordinator)
        XCTAssertEqual(coordinator.state, .undone(restoredCount: 0, failedCount: 1))
    }

    func testRecordWithOnlyAnUnfinishedDeleteOffersNoUndo() {
        let item = CleanupItem(originalPath: "/a", trashedPath: nil, sizeBytes: 1, reason: "", riskLevel: .safe,
                               route: .permanent)
        let record = CleanupTransaction(profileName: "test", isDryRun: false, items: [], unfinishedDeletions: [item])

        XCTAssertNil(CleanupUndoPlan.restorable(in: record))
    }
}
