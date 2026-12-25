import XCTest
import PareCore
@testable import PareApp

@MainActor
final class HistoryViewModelTests: XCTestCase {

    private var storeDir: URL!
    private var store: CleanupTransactionStore!

    override func setUp() async throws {
        storeDir = FileManager.default.temporaryDirectory
            .appending(path: "HistoryViewModelTests-\(UUID().uuidString)")
        store = CleanupTransactionStore(directory: storeDir)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: storeDir)
    }

    private func makeTransaction(
        secondsAgo: TimeInterval,
        profileName: String = "test"
    ) -> CleanupTransaction {
        CleanupTransaction(
            timestamp: Date().addingTimeInterval(-secondsAgo),
            profileName: profileName,
            isDryRun: false,
            items: [
                CleanupItem(
                    originalPath: "/Users/test/Library/Caches/x.bin",
                    trashedPath: nil,
                    sizeBytes: 1024,
                    reason: "Test",
                    riskLevel: .safe
                ),
            ]
        )
    }

    // MARK: - Loading

    func testInitLoadsTransactionsNewestFirst() throws {
        try store.save(makeTransaction(secondsAgo: 3600, profileName: "older"))
        try store.save(makeTransaction(secondsAgo: 60, profileName: "newer"))

        let vm = HistoryViewModel(store: store)

        XCTAssertEqual(vm.transactions.map(\.profileName), ["newer", "older"])
    }

    func testLoadWithEmptyStoreYieldsNoTransactions() {
        let vm = HistoryViewModel(store: store)
        XCTAssertTrue(vm.transactions.isEmpty)
    }

    // MARK: - Clear

    func testClearAllEmptiesStoreAndMemory() throws {
        try store.save(makeTransaction(secondsAgo: 60))
        let vm = HistoryViewModel(store: store)
        XCTAssertEqual(vm.transactions.count, 1)

        vm.requestClear()
        vm.confirmClear()

        XCTAssertTrue(vm.transactions.isEmpty)
        XCTAssertTrue(try store.loadAll().isEmpty)
    }

    /// A failed clear must be visible, keep the records on screen, and not leak the store path.
    func testClearAllFailureSurfacesGenericErrorAndKeepsTransactions() throws {
        try store.save(makeTransaction(secondsAgo: 60))
        let vm = HistoryViewModel(store: store)
        XCTAssertEqual(vm.transactions.count, 1)
        // A regular file where the directory should be makes deleteAll throw.
        try FileManager.default.removeItem(at: storeDir)
        try Data("not a directory".utf8).write(to: storeDir)

        vm.requestClear()
        vm.confirmClear()

        let message = try XCTUnwrap(vm.errorMessage)
        XCTAssertFalse(message.contains(storeDir.path), message)
        XCTAssertEqual(vm.transactions.count, 1)
    }

    func testClearAllSuccessLeavesNoError() throws {
        try store.save(makeTransaction(secondsAgo: 60))
        let vm = HistoryViewModel(store: store)

        vm.requestClear()
        vm.confirmClear()

        XCTAssertNil(vm.errorMessage)
    }

    // MARK: - Restore

    /// A real clean of `names`, listed by a view model on the same store and engine.
    private func cleanedHistory(_ names: [String], in fixture: HermeticCleanupFixture) async throws -> HistoryViewModel {
        let findings = try names.map { name in
            ScanFinding(category: .userCaches, riskLevel: .safe, reason: "Test", path: try fixture.makeFile(named: name).path,
                        sizeBytes: 4, lastUsed: nil, confidence: 1)
        }
        let engine = fixture.makeEngine()
        _ = try await engine.clean(findings: findings, profileName: "all")
        return HistoryViewModel(store: fixture.store, engine: engine)
    }

    private func statuses(_ vm: HistoryViewModel) throws -> [HistoryItemStatus] {
        HistoryRecordSummary(transaction: try XCTUnwrap(vm.transactions.first), places: vm.itemPlaces)
            .rows.map(\.status)
    }

    func testRestoreAllSaysWhatStayedAndRetriesOnlyThat() async throws {
        let fixture = try HermeticCleanupFixture(name: "RestoreAll")
        defer { fixture.remove() }
        let vm = try await cleanedHistory(["a.bin", "b.bin"], in: fixture)
        let remade = try fixture.makeFile(named: "b.bin", contents: "new")
        let record = try XCTUnwrap(vm.transactions.first)

        await vm.restoreAll(in: record)

        XCTAssertEqual(try statuses(vm), [.restored, .restorable])
        let report = try XCTUnwrap(vm.restoreReports[record.id])
        XCTAssertEqual(report.title, "Restored 1 of 2 items.")
        XCTAssertEqual(report.message(for: record.items[1]), "A new copy is already there. The old one stays in the Trash.")
        XCTAssertEqual(try String(contentsOf: remade, encoding: .utf8), "new")

        try FileManager.default.removeItem(at: remade)
        await vm.restoreAll(in: try XCTUnwrap(vm.transactions.first))

        XCTAssertEqual(try statuses(vm), [.restored, .restored])
        XCTAssertEqual(vm.restoreReports[record.id]?.failures, [])
        XCTAssertEqual(try String(contentsOf: remade, encoding: .utf8), "test")
        vm.load()
        XCTAssertEqual(try statuses(vm), [.restored, .restored], "the marks are on disk")
    }

    func testOnlyAButtonThatPutSomethingBackSaysSo() async throws {
        let fixture = try HermeticCleanupFixture(name: "RestoreTellsApps")
        defer { fixture.remove() }
        let vm = try await cleanedHistory(["a.bin", "b.bin"], in: fixture)
        let record = try XCTUnwrap(vm.transactions.first)
        let remade = try fixture.makeFile(named: "a.bin", contents: "new")
        var told = 0
        vm.onRestored = { told += 1 }

        await vm.restoreItem(record.items[0], in: record)
        XCTAssertEqual(told, 0, "a new copy is there, so nothing moved")

        await vm.restoreItem(record.items[1], in: record)
        XCTAssertEqual(told, 1)

        try FileManager.default.removeItem(at: remade)
        _ = await vm.restoreForTask(recordID: record.id, onlyPaths: nil)
        XCTAssertEqual(try statuses(vm), [.restored, .restored])
        XCTAssertEqual(told, 1, "the task reads its own list again")
    }

    func testARestoreMakesTheAppsListReadAgain() {
        let store = SnapshotFixtures.makeModelStore()
        store.apps.loadState = .loaded

        store.history.onRestored()

        XCTAssertTrue(store.apps.needsReload)
    }

    func testATaskRestoresARecordByItsIDThroughTheSameRestore() async throws {
        let fixture = try HermeticCleanupFixture(name: "RestoreForTask")
        defer { fixture.remove() }
        let vm = try await cleanedHistory(["a.bin", "b.bin"], in: fixture)
        let remade = try fixture.makeFile(named: "b.bin", contents: "new")
        let record = try XCTUnwrap(vm.transactions.first)
        // The task that asks holds the Progress slot itself.
        vm.busyCheck = { "Undoing the uninstall" }

        let first = await vm.restoreForTask(recordID: record.id, onlyPaths: nil)

        guard case .report(let report, _) = first else { return XCTFail("expected a report, got \(first)") }
        XCTAssertEqual(report.restoredPaths, [record.items[0].originalPath])
        XCTAssertEqual(report.failures.map(\.reason), [.replaced])
        XCTAssertEqual(try String(contentsOf: remade, encoding: .utf8), "new", "never overwritten")
        XCTAssertEqual(try statuses(vm), [.restored, .restorable])
        XCTAssertEqual(vm.restoreReports[record.id], report)
        XCTAssertNil(vm.restoringRecordID)

        try FileManager.default.removeItem(at: remade)
        let second = await vm.restoreForTask(recordID: record.id, onlyPaths: [record.items[1].originalPath])

        guard case .report(let retried, _) = second else { return XCTFail("expected a report, got \(second)") }
        XCTAssertEqual(retried.restoredPaths, [record.items[1].originalPath])
        XCTAssertEqual(try statuses(vm), [.restored, .restored])
        let third = await vm.restoreForTask(recordID: record.id, onlyPaths: nil)
        XCTAssertEqual(third, .nothingLeft(alreadyBack: record.items.map(\.originalPath)))
    }

    func testATaskAskingForARecordHistoryRestoredChangesNothing() async throws {
        let fixture = try HermeticCleanupFixture(name: "RestoreForTaskAgain")
        defer { fixture.remove() }
        let vm = try await cleanedHistory(["a.bin"], in: fixture)
        let record = try XCTUnwrap(vm.transactions.first)
        let path = record.items[0].originalPath
        await vm.restoreAll(in: record)
        // Used since: the Undo of the task must not touch it.
        try "edited".write(toFile: path, atomically: true, encoding: .utf8)

        let answer = await vm.restoreForTask(recordID: record.id, onlyPaths: nil)

        XCTAssertEqual(answer, .nothingLeft(alreadyBack: [path]))
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "edited")
        XCTAssertEqual(try statuses(vm), [.restored])
    }

    func testATaskIsToldWhichItemsHistoryRestoredBefore() async throws {
        let fixture = try HermeticCleanupFixture(name: "RestoreForTaskRest")
        defer { fixture.remove() }
        let vm = try await cleanedHistory(["a.bin", "b.bin"], in: fixture)
        let record = try XCTUnwrap(vm.transactions.first)
        await vm.restoreItem(record.items[0], in: record)

        let answer = await vm.restoreForTask(recordID: record.id, onlyPaths: nil)

        guard case .report(let report, let before) = answer else { return XCTFail("expected a report, got \(answer)") }
        XCTAssertEqual(before, [record.items[0].originalPath])
        XCTAssertEqual(report.restoredPaths, [record.items[1].originalPath])
        XCTAssertEqual(try statuses(vm), [.restored, .restored])
    }

    func testATaskAskingForARecordThatIsGoneOrBrokenGetsUnreadable() async throws {
        let fixture = try HermeticCleanupFixture(name: "RestoreForTaskUnreadable")
        defer { fixture.remove() }
        let vm = try await cleanedHistory(["a.bin"], in: fixture)
        let record = try XCTUnwrap(vm.transactions.first)

        let missing = await vm.restoreForTask(recordID: UUID(), onlyPaths: nil)
        XCTAssertEqual(missing, .unreadable)

        try Data("{".utf8).write(to: fixture.root.appending(path: "transactions/\(record.id.uuidString).json"))
        let broken = await vm.restoreForTask(recordID: record.id, onlyPaths: nil)
        XCTAssertEqual(broken, .unreadable)
        XCTAssertEqual(try statuses(vm), [.restorable], "nothing moved")
    }

    func testRestoringOneItemLeavesTheOthersRestorable() async throws {
        let fixture = try HermeticCleanupFixture(name: "RestoreOne")
        defer { fixture.remove() }
        let vm = try await cleanedHistory(["a.bin", "b.bin"], in: fixture)
        let record = try XCTUnwrap(vm.transactions.first)

        await vm.restoreItem(record.items[0], in: record)

        XCTAssertNil(vm.restoringRecordID)
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(try statuses(vm), [.restored, .restorable])
    }

    func testAnItemGoneFromTheTrashOffersNoRestore() async throws {
        let fixture = try HermeticCleanupFixture(name: "TrashGone")
        defer { fixture.remove() }
        let vm = try await cleanedHistory(["a.bin", "b.bin"], in: fixture)
        let trashed = try XCTUnwrap(vm.transactions.first?.items.first?.trashedPath)
        try FileManager.default.removeItem(atPath: trashed)

        await vm.refreshTrashPresence()

        XCTAssertEqual(try statuses(vm), [.notInTrash, .restorable])
    }

    /// The mark cannot be saved then, so the card must say so and keep every row.
    func testAnUnreadableRecordKeepsItsRowsAndReportsTheFailedMark() async throws {
        let fixture = try HermeticCleanupFixture(name: "UnreadableRecord")
        defer { fixture.remove() }
        let vm = try await cleanedHistory(["a.bin", "b.bin"], in: fixture)
        let record = try XCTUnwrap(vm.transactions.first)
        try Data("{".utf8).write(to: fixture.root.appending(path: "transactions/\(record.id.uuidString).json"))

        await vm.restoreItem(record.items[0], in: record)

        XCTAssertEqual(try statuses(vm), [.restored, .restorable])
        XCTAssertEqual(vm.errorMessage, "History could not be saved.")
    }

    /// Both records name the same path in the Trash; only the newer one still has its item there.
    func testARecordWhoseTrashNameWasReusedOffersNoRestore() async throws {
        let fixture = try HermeticCleanupFixture(name: "ReusedTrashName")
        defer { fixture.remove() }
        let old = try await cleanedHistory(["dist"], in: fixture)
        let oldRecord = try XCTUnwrap(old.transactions.first)
        try FileManager.default.removeItem(atPath: try XCTUnwrap(oldRecord.items[0].trashedPath))
        let vm = try await cleanedHistory(["dist"], in: fixture)

        await vm.refreshTrashPresence()

        XCTAssertEqual(Set(vm.transactions.flatMap(\.items).compactMap(\.trashedPath)).count, 1, "precondition")
        for record in vm.transactions {
            let isOld = record.id == oldRecord.id
            let statuses = HistoryRecordSummary(transaction: record, places: vm.itemPlaces).rows.map(\.status)
            XCTAssertEqual(statuses, [isOld ? .notInTrash : .restorable])
            XCTAssertEqual(vm.showsTrashHint(for: record), !isOld)
        }
    }

    func testPermanentlyDeletedItemHasNoTrashHintAndNothingToRestore() async throws {
        let item = CleanupItem(originalPath: "/Users/test/.npm/_cacache", trashedPath: nil, sizeBytes: 1024,
                               reason: "Test", riskLevel: .safe, route: .permanent)
        let record = CleanupTransaction(profileName: "test", isDryRun: false, items: [item])
        try store.save(record)
        let vm = HistoryViewModel(store: store)

        await vm.refreshTrashPresence()
        await vm.restoreAll(in: record)

        XCTAssertFalse(vm.showsTrashHint(for: record))
        XCTAssertNil(vm.restoreReports[record.id])
    }

    // MARK: - Empty-the-Trash hint

    private func makeTrashedTransaction(trashedPaths: [String?]) -> CleanupTransaction {
        CleanupTransaction(
            profileName: "test",
            isDryRun: false,
            items: trashedPaths.enumerated().map { index, trashed in
                CleanupItem(
                    originalPath: "/Users/test/Library/Caches/item\(index)",
                    trashedPath: trashed,
                    sizeBytes: 1024,
                    reason: "Test",
                    riskLevel: .safe
                )
            },
            freeBytesBefore: 0,
            freeBytesAfter: 0
        )
    }

    func testTrashHintShowsWhileAnyTrashedItemStillExists() async throws {
        let partly = makeTrashedTransaction(trashedPaths: ["/fake/.Trash/a", "/fake/.Trash/gone"])
        try store.save(partly)
        let vm = HistoryViewModel(store: store, placeOf: { $0.trashedPath == "/fake/.Trash/a" ? .inTrash : .gone })

        await vm.refreshTrashPresence()

        let record = try XCTUnwrap(vm.transactions.first)
        XCTAssertTrue(vm.showsTrashHint(for: record))
    }

    func testTrashHintHiddenOnceTrashIsEmptiedOrItemsRestored() async throws {
        try store.save(makeTrashedTransaction(trashedPaths: ["/fake/.Trash/a", nil]))
        let vm = HistoryViewModel(store: store, placeOf: { $0.trashedPath == nil ? nil : .gone })

        await vm.refreshTrashPresence()

        let record = try XCTUnwrap(vm.transactions.first)
        XCTAssertFalse(vm.showsTrashHint(for: record))
    }

    func testTrashHintHiddenBeforeTheExistenceCheckLands() throws {
        try store.save(makeTrashedTransaction(trashedPaths: ["/fake/.Trash/a"]))
        let vm = HistoryViewModel(store: store, placeOf: { _ in .inTrash })

        let record = try XCTUnwrap(vm.transactions.first)
        XCTAssertFalse(vm.showsTrashHint(for: record))
    }

    func testIDsWithItemsInTrashChecksEveryRecordSeparately() {
        let kept = makeTrashedTransaction(trashedPaths: ["/fake/.Trash/kept"])
        let emptied = makeTrashedTransaction(trashedPaths: ["/fake/.Trash/emptied"])
        let dryRun = makeTrashedTransaction(trashedPaths: [nil])

        let records = [kept, emptied, dryRun]
        let places = HistoryViewModel.places(in: records) { item in
            item.trashedPath.map { $0 == "/fake/.Trash/kept" ? .inTrash : .gone }
        }

        XCTAssertEqual(HistoryViewModel.idsWithItemsInTrash(records, places: places), [kept.id])
    }

    func testTrashHintStaysWhenTheTrashIsUnreadable() async throws {
        try store.save(makeTrashedTransaction(trashedPaths: ["/fake/.Trash/a"]))
        let vm = HistoryViewModel(store: store, placeOf: { _ in .unreadable })

        await vm.refreshTrashPresence()

        let record = try XCTUnwrap(vm.transactions.first)
        XCTAssertTrue(vm.showsTrashHint(for: record))
    }

    func testOnlyMissingEntryErrnosCountAsGone() {
        XCTAssertEqual([EPERM, EACCES].map(EntryPresence.init(lstatErrno:)), [.unknown, .unknown])
        XCTAssertEqual([ENOENT, ENOTDIR].map(EntryPresence.init(lstatErrno:)), [.missing, .missing])
    }

    func testPresenceOnRealPathsDoesNotFollowLinks() throws {
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        let file = storeDir.appending(path: "present.txt")
        try Data("x".utf8).write(to: file)
        let dangling = storeDir.appending(path: "dangling")
        try FileManager.default.createSymbolicLink(atPath: dangling.path, withDestinationPath: "/nonexistent-\(UUID())")

        XCTAssertEqual(EntryPresence(path: file.path), .present)
        XCTAssertEqual(EntryPresence(path: dangling.path), .present, "the link itself is still in the Trash")
        for path in ["missing", "no-dir/missing", "present.txt/child"] {
            XCTAssertEqual(EntryPresence(path: storeDir.appending(path: path).path), .missing, path)
        }
    }

    // MARK: - Formatting

    func testFormattedBytesUsesFileStyleUnits() {
        let vm = HistoryViewModel(store: store)
        let formatted = vm.formattedBytes(1_048_576)
        XCTAssertTrue(formatted.contains("MB"), formatted)
    }

    func testFormattedDateIsNonEmptyAndStable() {
        let vm = HistoryViewModel(store: store)
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        let first = vm.formattedDate(date)
        XCTAssertFalse(first.isEmpty)
        XCTAssertEqual(first, vm.formattedDate(date))
    }
}
