import XCTest
@testable import PareCore

final class CleanupSkipReasonTests: XCTestCase {

    private struct Failure: Error {}

    private func item(_ error: CleanupError, path: String = "/a") -> CleanupSkippedItem {
        CleanupSkippedItem(path: path, error: error)
    }

    func testEachRefusalHasOnePlainLine() {
        let cases: [(error: CleanupError, line: String?)] = [
            (.inUse("/a", holder: "tail (pid 9)"), "1 item skipped: in use."),
            (.inUse("/a", holder: InUseGate.unavailableProjectHolder), "1 item skipped: couldn't check if in use."),
            (.inUse("/a", holder: XcodeActivity.unknown.openHolder), "1 item skipped: couldn't check if in use."),
            (.tooNew("/a"), "1 item skipped: too recent."),
            (.holdsUserWork("/a", .linkedWorktree), "1 item skipped: may hold your own files."),
            (.holdsProtectedContent("/a"), "1 item skipped: holds items Pare never cleans."),
            (
                .holdsReportOnly("/a", ReportOnlyNote(name: "dump.sql", isFile: true)),
                "1 item skipped: holds items Pare only reports."
            ),
            (.tooLargeToCheck("/a"), "1 item skipped: too large to check."),
            (.contentsUnreadable("/a"), "1 item skipped: couldn't be read."),
            (.excludedByUser("/a"), "1 item skipped: excluded by you."),
            (.versionKept("/a", reason: "running"), "1 item skipped: still needed."),
            (.notGitIgnored("/a"), "1 item skipped: not ignored by git."),
            (.gitCheckFailed("/a"), "1 item skipped: couldn't check with git."),
            (.fileNotFound("/a"), "1 item skipped: already gone."),
            (.trashFailed("/a", Failure()), "1 item skipped: couldn't be removed."),
            (.permanentDeleteFailed("/a", Failure(), mayBePartial: false), "1 item skipped: couldn't be removed."),
            // Part of it may be gone, so it was not skipped; the card has another line for it.
            (.permanentDeleteFailed("/a", Failure(), mayBePartial: true), nil),
        ]
        for testCase in cases {
            XCTAssertEqual(
                CleanupSkipGroup.groups(for: [item(testCase.error)]).map(\.line), testCase.line.map { [$0] } ?? [],
                "\(testCase.error)"
            )
        }
    }

    func testItemsAreGroupedCountedAndCapped() throws {
        let recent = (0..<(CleanupSkipGroup.itemLimit + 5)).map { item(.tooNew("/r\($0)"), path: "/r\($0)") }
        let open = item(.inUse("/o", holder: "Chrome; quit Chrome first"), path: "/o")

        let groups = CleanupSkipGroup.groups(for: recent + [open])

        XCTAssertEqual(groups.map(\.line), ["1 item skipped: in use.", "25 items skipped: too recent."])
        XCTAssertEqual(groups.first?.items, [.init(path: "/o", detail: "Chrome")], "old advice to quit it would be wrong in History")
        XCTAssertEqual(groups.last?.items.count, CleanupSkipGroup.itemLimit)
    }

    func testAHeldFolderNamesWhatIsInside() {
        let held = item(.holdsReportOnly("/a", ReportOnlyNote(name: "dump.sql", isFile: true)))

        XCTAssertEqual(CleanupSkipGroup.groups(for: [held]).first?.items, [.init(path: "/a", detail: "dump.sql")])
        XCTAssertEqual(held.error.errorDescription, "Skipped: Holds a file Pare only reports: dump.sql in /a")
    }

    func testTheRecordKeepsWhyItemsStayed() async throws {
        let root = URL(fileURLWithPath: "/private/tmp/CleanupSkipReasonTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let caches = root.appending(path: "Library/Caches/com.pare.test")
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        let files = ["cleaned", "excluded"].map { caches.appending(path: $0) }
        for file in files { try Data("x".utf8).write(to: file) }
        let store = CleanupTransactionStore(directory: root.appending(path: "transactions"))
        let excluded = ExclusionList(entries: [ExclusionEntry(path: files[1].path)])
        let engine = CleanupEngineFixture.make(
            store: store, projectRootsProvider: { [] }, exclusionsProvider: { excluded }, now: { .distantFuture },
            trashItem: { url in
                try FileManager.default.removeItem(at: url)
                return URL(fileURLWithPath: "/nonexistent/Trash/x")
            }
        )
        let findings = files.map {
            ScanFinding(category: .userCaches, riskLevel: .safe, reason: "test", path: $0.path, sizeBytes: 1,
                        lastUsed: nil, confidence: 1)
        }

        _ = try await engine.clean(findings: findings, profileName: "all")

        let record = try XCTUnwrap(store.loadAll().first)
        XCTAssertEqual(record.items.map(\.originalPath), [files[0].path])
        XCTAssertEqual(record.skipped, [CleanupSkipGroup(reason: .excluded, count: 1, items: [.init(path: files[1].path)])])
    }

    func testOldRecordsAndUnknownReasonsStillLoad() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        func record(extra: String) throws -> CleanupTransaction {
            try decoder.decode(CleanupTransaction.self, from: Data("""
            { "id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "isDryRun": false, "profileName": "all",
              "timestamp": "2026-09-01T10:00:00Z"\(extra),
              "items": [ { "originalPath": "/a", "reason": "cache", "riskLevelRaw": "safe", "sizeBytes": 42,
                           "trashedPath": "/nonexistent/Trash/a" } ] }
            """.utf8))
        }

        let old = try record(extra: "")
        XCTAssertEqual(old.skipped, [])
        XCTAssertFalse(old.items[0].wasRestored(), "gone from the Trash alone does not mean Pare put it back")

        let newer = try record(extra: #", "skippedIfAny": [ { "reasonRaw": "fromLater", "count": 2, "items": [] } ]"#)
        XCTAssertEqual(newer.skipped.map(\.line), ["2 items skipped."])
    }
}
