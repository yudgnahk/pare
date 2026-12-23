import XCTest
import PareCore
@testable import PareApp

/// Records go through the real store, so these cover decoding as well as the rows History shows.
final class HistoryRecordSummaryTests: XCTestCase {

    private var directory: URL!
    private var store: CleanupTransactionStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "HistoryRecordSummary-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = CleanupTransactionStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func item(_ path: String, trashedPath: String? = nil, route: DeletionRoute) -> CleanupItem {
        CleanupItem(originalPath: path, trashedPath: trashedPath, sizeBytes: 10, reason: "Test", riskLevel: .safe,
                    route: route)
    }

    private func savedSummary(_ items: [CleanupItem], unfinished: [CleanupItem] = []) throws -> HistoryRecordSummary {
        try store.save(CleanupTransaction(
            profileName: "all", isDryRun: false, items: items, unfinishedDeletions: unfinished
        ))
        return HistoryRecordSummary(transaction: try XCTUnwrap(store.loadAll().first))
    }

    func testDeletedItemHasNoRestoreAndTrashItemKeepsIt() throws {
        let summary = try savedSummary([
            item("/cache", route: .permanent), item("/file", trashedPath: "/Trash/file", route: .trash),
        ])

        XCTAssertEqual(summary.rows.map(\.status), [.deleted, .restorable])
        XCTAssertEqual(summary.rows.first?.status.label, "Deleted")
        XCTAssertFalse(summary.hasUnfinished)
    }

    func testUnfinishedDeleteIsShownInsteadOfZeroItems() throws {
        let summary = try savedSummary([], unfinished: [item("/cache", route: .permanent)])

        XCTAssertEqual(summary.rows.map(\.status), [.unfinished])
        XCTAssertEqual(summary.countText, "1 delete unfinished")
        XCTAssertTrue(summary.hasUnfinished)
        XCTAssertNil(summary.sizeBytes)
    }

    func testRecordFromAnOlderVersionStillRestores() throws {
        let id = UUID()
        let json = """
        {"id": "\(id.uuidString)", "timestamp": "2026-06-01T10:00:00Z", "profileName": "all", "isDryRun": false,
         "items": [{"originalPath": "/file", "trashedPath": "/Trash/file", "sizeBytes": 10, "reason": "Test",
                    "riskLevelRaw": "safe"}]}
        """
        try Data(json.utf8).write(to: directory.appending(path: "\(id.uuidString).json"))

        let summary = HistoryRecordSummary(transaction: try XCTUnwrap(store.loadAll().first))

        XCTAssertEqual(summary.rows.map(\.status), [.restorable])
        XCTAssertEqual(summary.countText, "1 item")
        XCTAssertEqual(summary.sizeBytes, 10)
    }
}
