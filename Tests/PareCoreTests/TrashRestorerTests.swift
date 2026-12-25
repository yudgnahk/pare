import XCTest
@testable import PareCore

/// Restores go through the real engine; only the crash and failure cases drive `TrashRestorer`, which the engine uses, directly.
final class TrashRestorerTests: XCTestCase {

    private var root: URL!
    private var store: CleanupTransactionStore!
    private var caches: URL { root.appending(path: "Library/Caches/com.pare.test") }
    private var trash: URL { root.appending(path: "Trash") }
    private var records: URL { root.appending(path: "transactions") }

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/TrashRestorerTests-\(UUID().uuidString)")
        for folder in [caches, trash, records] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        store = CleanupTransactionStore(directory: records)
    }

    override func tearDownWithError() throws {
        for folder in [records, trash] {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        }
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    private func makeEngine() -> CleanupEngine {
        let trash = self.trash
        return CleanupEngineFixture.make(
            store: store,
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            now: { .distantFuture },
            trashItem: { try FakeTrash.move($0, into: trash) }
        )
    }

    private func write(_ path: String, _ contents: String = "old") throws -> URL {
        let url = caches.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        return url
    }

    private func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    /// Cleans `urls` through the engine and returns the saved record.
    private func clean(_ urls: [URL]) async throws -> CleanupTransaction {
        let findings = urls.map {
            ScanFinding(category: .userCaches, riskLevel: .safe, reason: "test", path: $0.path, sizeBytes: 3,
                        lastUsed: nil, confidence: 1)
        }
        let result = try await makeEngine().clean(findings: findings, profileName: "all")
        XCTAssertEqual(result.succeeded.count, urls.count, "\(result.skipped)")
        return try stored(try XCTUnwrap(result.transaction).id)
    }

    private func stored(_ id: UUID) throws -> CleanupTransaction { try XCTUnwrap(try store.load(id: id)) }

    // MARK: - Marking

    func testARestoredItemIsMarkedAndNeverMovedAgain() async throws {
        let files = [try write("a"), try write("b")]
        let record = try await clean(files)

        let first = await makeEngine().restore(transaction: record.replacingItems([record.items[0]]))
        XCTAssertEqual(first.restored, [files[0].path])
        XCTAssertNil(first.recordSaveError)
        let saved = try stored(record.id)
        XCTAssertEqual(saved.items.map { $0.restoredAt != nil }, [true, false])
        XCTAssertEqual(saved.items.map(\.trashedPath), record.items.map(\.trashedPath))

        try Data("edited".utf8).write(to: files[0])
        // The record as it was before: what an open window may still hold.
        let second = await makeEngine().restore(transaction: record)
        XCTAssertEqual(second.failed, [])
        XCTAssertEqual(Set(second.restored), Set(files.map(\.path)))
        XCTAssertEqual(try read(files[0]), "edited")
        XCTAssertTrue(try stored(record.id).items.allSatisfy { $0.restoredAt != nil })
    }

    func testALongRecordIsRestoredAndMarkedWhole() async throws {
        let files = try (0..<(TrashRestorer.groupSize * 2 + 5)).map { try write("f\($0)") }
        let record = try await clean(files)

        let outcome = await makeEngine().restore(transaction: record)

        XCTAssertEqual(outcome.restored.count, files.count)
        XCTAssertTrue(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertTrue(try stored(record.id).items.allSatisfy { $0.restoredAt != nil && $0.restoreStartedAt == nil })
    }

    /// Restored first to last, the inner file would recreate its folder and keep the folder itself in the Trash.
    func testAFolderComesBackBeforeWhatWasTakenOutOfIt() async throws {
        let inner = try write("folder/inner")
        let other = try write("folder/other")
        let record = try await clean([inner, other.deletingLastPathComponent()])

        let outcome = await makeEngine().restore(transaction: record)

        XCTAssertEqual(outcome.failed, [])
        XCTAssertEqual([try read(inner), try read(other)], ["old", "old"])
    }

    func testClearedHistoryIsNotWrittenBack() async throws {
        let file = try write("a")
        let record = try await clean([file])
        try store.deleteAll()

        let outcome = await makeEngine().restore(transaction: record)

        XCTAssertEqual(outcome.restored, [file.path])
        XCTAssertNil(outcome.recordSaveError)
        XCTAssertTrue(try store.loadAll().isEmpty)
    }

    func testAnUnsavableRecordStillGivesTheFileBackAndSaysSo() async throws {
        let file = try write("a")
        let record = try await clean([file])
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: records.path)

        let outcome = await makeEngine().restore(transaction: record)

        XCTAssertEqual(outcome.restored, [file.path])
        XCTAssertNotNil(outcome.recordSaveError)
        XCTAssertEqual(try read(file), "old")
    }

    // MARK: - Something at the old path

    func testAnExistingItemIsNeverOverwrittenOrMergedAndARetryWorks() async throws {
        let file = try write("file")
        let folder = try write("cache/old").deletingLastPathComponent()
        let record = try await clean([file, folder])
        let newFile = try write("file", "new")
        let newInside = try write("cache/new", "new")

        let blocked = await makeEngine().restore(transaction: record)

        XCTAssertEqual(blocked.restored, [])
        XCTAssertEqual(blocked.failed.map(\.reason), [.replaced, .replaced])
        XCTAssertTrue(blocked.failed.allSatisfy(\.canRetry))
        XCTAssertEqual([try read(newFile), try read(newInside)], ["new", "new"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["new"])
        XCTAssertTrue(record.items.allSatisfy { EntryPresence(path: $0.trashedPath ?? "") == .present })
        XCTAssertTrue(try stored(record.id).items.allSatisfy { !$0.wasRestored() })

        try FileManager.default.removeItem(at: file)
        try FileManager.default.removeItem(at: folder)
        let retried = await makeEngine().restore(transaction: try stored(record.id))

        XCTAssertEqual(retried.failed, [])
        XCTAssertEqual(try read(file), "old")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["old"])
    }

    /// Even an empty folder or a dangling link made in the last moment stays.
    func testTheMoveItselfRefusesAnExistingDestination() throws {
        let source = try write("source/file").deletingLastPathComponent()
        let folder = caches.appending(path: "empty")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let link = caches.appending(path: "dangling")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/nonexistent/pare")

        for destination in [folder, link] {
            XCTAssertThrowsError(try TrashRestorer.moveWithoutOverwriting(from: source, to: destination)) { error in
                XCTAssertEqual((error as? POSIXError)?.code, .EEXIST, destination.lastPathComponent)
            }
        }
        XCTAssertEqual(EntryPresence(path: source.path), .present)
    }

    func testAnItemGoneFromTheTrashSaysSoAndIsNotCalledRestored() async throws {
        let file = try write("a")
        let record = try await clean([file])
        try FileManager.default.removeItem(atPath: try XCTUnwrap(record.items[0].trashedPath))

        let outcome = await makeEngine().restore(transaction: record)

        XCTAssertEqual(outcome.failed, [RestoreFailure(path: file.path, reason: .notInTrash)])
        XCTAssertFalse(outcome.failed[0].canRetry)
        XCTAssertFalse(try stored(record.id).items[0].wasRestored())
    }

    // MARK: - A freed name in the Trash

    /// Empties the Trash, then trashes `second`, which gets the name `first` had there.
    private func cleanReusingTheName(_ first: URL, _ second: URL) async throws -> (old: CleanupTransaction, new: CleanupTransaction) {
        let old = try await clean([first])
        try FileManager.default.removeItem(atPath: try XCTUnwrap(old.items[0].trashedPath))
        let new = try await clean([second])
        XCTAssertEqual(old.items[0].trashedPath, new.items[0].trashedPath, "precondition: the name was reused")
        return (old, new)
    }

    func testALaterItemWithTheSameNameInTheTrashIsNeverTaken() async throws {
        for isFolder in [false, true] {
            func item(_ project: String, _ contents: String) throws -> URL {
                let file = try write(isFolder ? "\(project)/cache/inner" : "\(project)/cache", contents)
                return isFolder ? file.deletingLastPathComponent() : file
            }
            let first = try item("a\(isFolder)", "first")
            let second = try item("b\(isFolder)", "second")
            let (old, new) = try await cleanReusingTheName(first, second)

            let refused = await makeEngine().restore(transaction: old)

            XCTAssertEqual(refused.restored, [])
            XCTAssertEqual(refused.failed.map(\.message), ["No longer in the Trash."])
            XCTAssertEqual(EntryPresence(path: first.path), .missing)
            XCTAssertFalse(try stored(old.id).items[0].wasRestored())

            let restored = await makeEngine().restore(transaction: new)
            XCTAssertEqual(restored.restored, [second.path])
            XCTAssertEqual(try read(isFolder ? second.appending(path: "inner") : second), "second")
        }
    }

    /// Without Full Disk Access the Trash cannot be read after the move, but the item keeps its inode there.
    func testAnItemIsRecognisedEvenWhenTheTrashWasUnreadableDuringTheClean() async throws {
        let trash = self.trash
        let file = try write("a")
        let finding = ScanFinding(category: .userCaches, riskLevel: .safe, reason: "test", path: file.path, sizeBytes: 3,
                                  lastUsed: nil, confidence: 1)
        let engine = CleanupEngineFixture.make(
            store: store, projectRootsProvider: { [] }, exclusionsProvider: { .empty }, now: { .distantFuture },
            trashItem: { url in
                let destination = try FakeTrash.move(url, into: trash)
                try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: trash.path)
                return destination
            }
        )
        let result = try await engine.clean(findings: [finding], profileName: "all")
        let record = try stored(try XCTUnwrap(result.transaction).id)
        XCTAssertNotNil(record.items[0].trashedIdentity)

        let unreadable = await engine.restore(transaction: record)
        XCTAssertEqual(unreadable.failed.map(\.reason), [.trashUnreadable])

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: trash.path)
        let outcome = await engine.restore(transaction: record)
        XCTAssertEqual(outcome.restored, [file.path])
    }

    func testARecordWithoutAnIdentityIsStillRestorable() async throws {
        let file = try write("a")
        let record = try await clean([file])
        let onDisk = records.appending(path: "\(record.id.uuidString).json")
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: onDisk)) as? [String: Any])
        var items = try XCTUnwrap(json["items"] as? [[String: Any]])
        let identity = items[0].removeValue(forKey: "trashedIdentity")
        XCTAssertNotNil(identity)
        json["items"] = items
        try JSONSerialization.data(withJSONObject: json).write(to: onDisk)
        let old = try stored(record.id)
        XCTAssertNil(old.items[0].trashedIdentity)

        let outcome = await makeEngine().restore(transaction: old)

        XCTAssertEqual(outcome.restored, [file.path])
        XCTAssertEqual(try read(file), "old")
    }

    // MARK: - A disk that is not connected

    func testAnItemOnAMissingDiskSaysSoAndCanBeRetried() async throws {
        let missing = "/Volumes/PareTest-\(UUID().uuidString)"
        let inTrash = trash.appending(path: "x")
        try Data("old".utf8).write(to: inTrash)
        let cases = [
            (original: caches.appending(path: "x").path, trashed: missing + "/.Trashes/501/x"),
            (original: missing + "/project/x", trashed: inTrash.path),
        ]
        for testCase in cases {
            let item = CleanupItem(originalPath: testCase.original, trashedPath: testCase.trashed, sizeBytes: 3,
                                   reason: "test", riskLevel: .safe)
            let record = CleanupTransaction(profileName: "all", isDryRun: false, items: [item])
            try store.save(record)

            let outcome = await makeEngine().restore(transaction: record)

            XCTAssertEqual(outcome.failed.map(\.message), ["Its disk isn't connected."], testCase.trashed)
            XCTAssertTrue(outcome.failed.allSatisfy(\.canRetry), testCase.trashed)
        }
        XCTAssertEqual(EntryPresence(path: inTrash.path), .present)
    }

    // MARK: - A record that is still being written

    private final class Outcomes: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [RestoreResult] = []
        func append(_ value: RestoreResult) { lock.withLock { values.append(value) } }
        var all: [RestoreResult] { lock.withLock { values } }
    }

    /// The clean saves its first 20 items, then the user restores them while item 21 is on its way.
    func testARestoreWaitsUntilTheCleanIsDone() async throws {
        let files = try (0..<21).map { try write("f\($0)") }
        let last = files[20].path
        let store = try XCTUnwrap(self.store)
        let trash = self.trash
        let during = Outcomes()
        let engine = CleanupEngineFixture.make(
            store: store, projectRootsProvider: { [] }, exclusionsProvider: { .empty }, now: { .distantFuture },
            trashItem: { url in
                if url.path == last, let partial = try store.loadAll().first {
                    during.append(TrashRestorer(store: store).restore(partial))
                }
                return try FakeTrash.move(url, into: trash)
            }
        )
        let findings = files.map {
            ScanFinding(category: .userCaches, riskLevel: .safe, reason: "test", path: $0.path, sizeBytes: 3,
                        lastUsed: nil, confidence: 1)
        }

        let result = try await engine.clean(findings: findings, profileName: "all")

        let refused = try XCTUnwrap(during.all.first)
        XCTAssertEqual(refused.restored, [])
        XCTAssertEqual(refused.failed.map(\.reason), Array(repeating: .stillRunning, count: 20))
        XCTAssertTrue(refused.failed.allSatisfy(\.canRetry))
        let record = try stored(try XCTUnwrap(result.transaction).id)
        XCTAssertEqual(record.items.count, 21)
        let afterwards = await engine.restore(transaction: record)
        XCTAssertEqual(afterwards.failed, [])
        XCTAssertEqual(afterwards.restored.count, 21)
    }

    // MARK: - Interrupted restores

    /// The record as it is on disk during the move is what a crash right after the move leaves behind.
    func testACrashAfterTheMoveStillCountsAsRestored() async throws {
        let file = try write("a")
        let record = try await clean([file])
        let store = try XCTUnwrap(self.store)
        let duringMove = records.appending(path: "during-move")
        let onDisk = records.appending(path: "\(record.id.uuidString).json")
        let restorer = TrashRestorer(store: store, move: { source, destination in
            try FileManager.default.copyItem(at: onDisk, to: duringMove)
            try TrashRestorer.moveWithoutOverwriting(from: source, to: destination)
        })
        XCTAssertEqual(restorer.restore(record).restored, [file.path])

        try FileManager.default.removeItem(at: onDisk)
        try FileManager.default.moveItem(at: duringMove, to: onDisk)
        let crashed = try stored(record.id)
        XCTAssertNil(crashed.items[0].restoredAt)
        XCTAssertTrue(crashed.items[0].wasRestored())
        let finding = ScanFinding(category: .userCaches, riskLevel: .safe, reason: "test", path: file.path,
                                  sizeBytes: 3, lastUsed: nil, confidence: 1)
        XCTAssertEqual(RegrowthDetector(store: store).apply(to: [finding]).map(\.riskLevel), [.safe])

        let again = await makeEngine().restore(transaction: crashed)
        XCTAssertEqual(again.restored, [file.path])
        XCTAssertNotNil(try stored(record.id).items[0].restoredAt)
        XCTAssertEqual(try read(file), "old")
    }

    func testACrashBeforeTheMoveLeavesTheItemRestorable() async throws {
        let file = try write("a")
        let record = try await clean([file])
        let started = record.replacingItems([record.items[0].startingRestore(at: Date())])
        try store.save(started)
        XCTAssertFalse(try stored(record.id).items[0].wasRestored())

        let outcome = await makeEngine().restore(transaction: started)

        XCTAssertEqual(outcome.restored, [file.path])
        XCTAssertEqual(try read(file), "old")
    }

    /// A mark left by a crash before the move, then an emptied Trash and a new cache at the old path.
    func testAStartedMarkAloneNeverReadsRestored() async throws {
        let file = try write("a")
        let record = try await clean([file])
        let started = record.replacingItems([record.items[0].startingRestore(at: Date())])
        try store.save(started)
        try FileManager.default.removeItem(atPath: try XCTUnwrap(record.items[0].trashedPath))
        XCTAssertEqual(try stored(record.id).items[0].place(), .gone)

        _ = try write("a", "new")
        XCTAssertEqual(try stored(record.id).items[0].place(), .gone)
        XCTAssertFalse(try stored(record.id).items[0].wasRestored())

        let outcome = await makeEngine().restore(transaction: started)
        XCTAssertEqual(outcome.failed.map(\.reason), [.notInTrash])
        XCTAssertNil(try stored(record.id).items[0].restoredAt)
    }

    func testAnUnreadableRecordStillGivesTheFileBackAndSaysSo() async throws {
        let file = try write("a")
        let record = try await clean([file])
        try Data("{".utf8).write(to: records.appending(path: "\(record.id.uuidString).json"))

        let outcome = await makeEngine().restore(transaction: record)

        XCTAssertEqual(outcome.restored, [file.path])
        XCTAssertNotNil(outcome.recordSaveError)
    }

    func testAFailedMoveKeepsTheItemInTheTrashAndClearsTheMark() async throws {
        let file = try write("a")
        let record = try await clean([file])
        let store = try XCTUnwrap(self.store)
        let restorer = TrashRestorer(store: store, move: { _, _ in throw POSIXError(.EACCES) })

        let outcome = restorer.restore(record)

        XCTAssertEqual(outcome.failed.map(\.message), ["Couldn't be moved: Permission denied"])
        XCTAssertNil(try stored(record.id).items[0].restoreStartedAt)
        XCTAssertEqual(EntryPresence(path: try XCTUnwrap(record.items[0].trashedPath)), .present)
    }
}
