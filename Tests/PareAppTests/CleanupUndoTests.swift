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

        coordinator.confirm(.selected, reportOnly: .none, findings: [finding(cache, .developerPackageCaches)])
        await waitForCleanupToFinish(coordinator)

        XCTAssertEqual(coordinator.lastOutcome?.totals.kind, .permanentOnly)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertFalse(coordinator.canUndo)
    }

    func testUndoOfAMixedBatchCountsOnlyTheTrashItems() async throws {
        let cache = try fixture.makePermanentCache()
        let file = try fixture.makeFile(named: "trashed.bin")
        let coordinator = fixture.makeRoutedCoordinator()

        coordinator.confirm(.selected, reportOnly: .none, findings: [finding(cache, .developerPackageCaches), finding(file)])
        await waitForCleanupToFinish(coordinator)
        XCTAssertEqual(coordinator.lastOutcome?.totals.kind, .mixed)
        XCTAssertTrue(coordinator.canUndo)

        await undo(coordinator)

        XCTAssertEqual(coordinator.state, .undone(restoredCount: 1, failedCount: 0))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(coordinator.canUndo)
    }

    func testSecondUndoRetriesOnlyWhatFailed() async throws {
        let files = try ["kept.bin", "remade.bin"].map { try fixture.makeFile(named: $0) }
        let coordinator = fixture.makeRoutedCoordinator()
        coordinator.confirm(.selected, reportOnly: .none, findings: files.map { finding($0) })
        await waitForCleanupToFinish(coordinator)
        _ = try fixture.makeFile(named: "remade.bin", contents: "new")

        await undo(coordinator)
        XCTAssertEqual(coordinator.state, .undone(restoredCount: 1, failedCount: 1))
        XCTAssertEqual(
            coordinator.undoReport?.detail, "remade.bin: A new copy is already there. The old one stays in the Trash."
        )
        XCTAssertEqual(try String(contentsOf: files[1], encoding: .utf8), "new")
        XCTAssertTrue(coordinator.canUndo)

        try FileManager.default.removeItem(at: files[1])
        await undo(coordinator)
        XCTAssertEqual(coordinator.state, .undone(restoredCount: 1, failedCount: 0))
        XCTAssertNil(coordinator.undoReport?.detail)
        XCTAssertEqual(try String(contentsOf: files[1], encoding: .utf8), "test")
        XCTAssertFalse(coordinator.canUndo)
    }

    func testAnItemGoneFromTheTrashOffersNoRetry() async throws {
        let file = try fixture.makeFile(named: "emptied.bin")
        let coordinator = fixture.makeRoutedCoordinator()
        coordinator.confirm(.selected, reportOnly: .none, findings: [finding(file)])
        await waitForCleanupToFinish(coordinator)
        let trashed = try XCTUnwrap(coordinator.lastResult?.succeeded.first?.trashedPath)
        try FileManager.default.removeItem(atPath: trashed)

        await undo(coordinator)

        XCTAssertEqual(coordinator.state, .undone(restoredCount: 0, failedCount: 1))
        XCTAssertEqual(coordinator.undoReport?.detail, "emptied.bin: No longer in the Trash.")
        XCTAssertFalse(coordinator.canUndo)
    }

    /// Undo is given the Trash items only; the rest of the record must survive the marking.
    func testUndoMarksTheStoredRecordAndKeepsTheRestOfIt() async throws {
        let cache = try fixture.makePermanentCache()
        let file = try fixture.makeFile(named: "trashed.bin")
        let coordinator = fixture.makeRoutedCoordinator()
        coordinator.confirm(.selected, reportOnly: .none, findings: [finding(cache, .developerPackageCaches), finding(file)])
        await waitForCleanupToFinish(coordinator)

        await undo(coordinator)

        let record = try XCTUnwrap(fixture.store.loadAll().first)
        XCTAssertEqual(record.items.count, 2)
        XCTAssertEqual(record.items.filter { $0.restoredAt != nil }.map(\.originalPath), [file.path])
        XCTAssertEqual(record.freeBytesBefore, coordinator.lastResult?.transaction?.freeBytesBefore)
        XCTAssertNil(CleanupUndoPlan.restorable(in: record), "a restored item cannot be restored again")
    }

    func testReportListsThreeFailuresAndCountsTheRest() {
        let failures = (1...5).map { RestoreFailure(path: "/a/item\($0)", reason: .replaced) }
        let record = CleanupTransaction(profileName: "test", isDryRun: false, items: [])
        let report = RestoreReport(result: RestoreResult(
            restored: ["/a/ok"], failed: failures, record: record, recordSaveError: "disk full"
        ))

        XCTAssertEqual(report.title, "Restored 1 of 6 items.")
        let lines = report.detail?.components(separatedBy: "\n") ?? []
        XCTAssertEqual(lines.count, 5)
        XCTAssertEqual(lines.suffix(2), ["2 more in History.", "History could not be saved."])
    }

    func testARestoredLaunchAgentSaysWhenItStartsAgain() {
        let paths = ["/a/Library/LaunchAgents/com.acme.plist", "/a/Library/Preferences/com.acme.plist"]
        let items = paths.map { CleanupItem(originalPath: $0, trashedPath: "/t", sizeBytes: 1, reason: "", riskLevel: .review) }
        let record = CleanupTransaction(profileName: "Uninstall Acme", isDryRun: false, items: items)
        let report = RestoreReport(result: RestoreResult(restored: paths, failed: [], record: record, recordSaveError: nil))

        XCTAssertEqual(items.map(report.note(for:)), ["Starts again at your next login.", nil])
    }

    func testRecordWithOnlyAnUnfinishedDeleteOffersNoUndo() {
        let item = CleanupItem(originalPath: "/a", trashedPath: nil, sizeBytes: 1, reason: "", riskLevel: .safe,
                               route: .permanent)
        let record = CleanupTransaction(profileName: "test", isDryRun: false, items: [], unfinishedDeletions: [item])

        XCTAssertNil(CleanupUndoPlan.restorable(in: record))
    }
}
