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
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: records.path)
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
            trashItem: { url in
                let destination = trash.appending(path: "\(UUID().uuidString)-\(url.lastPathComponent)")
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            }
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
