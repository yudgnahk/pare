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
        XCTAssertEqual(summary.skipLines, [])
    }

    func testRestoredAndGoneItemsOfferNoRestore() throws {
        let items = [
            item("/a", trashedPath: "/Trash/a", route: .trash).restored(at: Date()),
            item("/b", trashedPath: "/Trash/b", route: .trash),
            item("/c", trashedPath: "/Trash/c", route: .trash),
        ]
        let summary = HistoryRecordSummary(
            transaction: CleanupTransaction(profileName: "all", isDryRun: false, items: items),
            places: [items[1]: .gone, items[2]: .inTrash]
        )

        XCTAssertEqual(summary.rows.map(\.status), [.restored, .notInTrash, .restorable])
        XCTAssertEqual(summary.rows.map(\.status.label), ["Restored", "Not in Trash", nil])
        XCTAssertEqual(summary.countText, "3 items · 1 restored")
        XCTAssertFalse(summary.offersRestoreAll, "one item left has its own button")
    }

    func testAnItemOnAMissingDiskSaysSoAndKeepsItsRestore() {
        let away = item("/a", trashedPath: "/Volumes/Away/.Trashes/501/a", route: .trash)
        let summary = HistoryRecordSummary(
            transaction: CleanupTransaction(profileName: "all", isDryRun: false, items: [away]),
            places: [away: .diskMissing]
        )

        XCTAssertEqual(summary.rows.map(\.status.label), ["Disk not connected"])
        XCTAssertEqual(summary.rows.map(\.status.offersRestore), [true])
    }

    func testTheJSONExportLeavesSkippedPathsOut() throws {
        let record = CleanupTransaction(
            profileName: "all", isDryRun: false, items: [item("/cleaned", trashedPath: "/Trash/x", route: .trash)],
            skipped: [CleanupSkipGroup(reason: .excluded, count: 1, items: [.init(path: "/private-folder", detail: "tail (pid 9)")])]
        )

        let data = try HistoryJSON.data(for: [record])

        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("private-folder") || text.contains("tail"), text)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let exported = try decoder.decode([CleanupTransaction].self, from: data)
        XCTAssertEqual(exported.map(\.id), [record.id])
        XCTAssertEqual(exported.first?.items, record.items)
    }

    func testSkipReasonsSurviveTheStore() throws {
        try store.save(CleanupTransaction(
            profileName: "all", isDryRun: false, items: [item("/a", trashedPath: "/Trash/a", route: .trash)],
            skipped: [CleanupSkipGroup(reason: .inUse, count: 1, items: [.init(path: "/b", detail: "tail (pid 9)")])]
        ))

        let summary = HistoryRecordSummary(transaction: try XCTUnwrap(store.loadAll().first))

        XCTAssertEqual(summary.skipLines.map(\.text), ["1 item skipped: in use."])
        XCTAssertEqual(summary.skipLines.first?.items, [.init(path: "/b", detail: "tail (pid 9)")])
    }
}
