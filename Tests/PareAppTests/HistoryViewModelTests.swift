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

        vm.clearAll()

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

        vm.clearAll()

        let message = try XCTUnwrap(vm.errorMessage)
        XCTAssertFalse(message.contains(storeDir.path), message)
        XCTAssertEqual(vm.transactions.count, 1)
    }

    func testClearAllSuccessLeavesNoError() throws {
        try store.save(makeTransaction(secondsAgo: 60))
        let vm = HistoryViewModel(store: store)

        vm.clearAll()

        XCTAssertNil(vm.errorMessage)
    }

    // MARK: - Restore failure surfaces an error

    func testRestoreItemWithoutTrashPathSetsErrorMessage() async {
        let vm = HistoryViewModel(store: store)
        let item = CleanupItem(
            originalPath: "/Users/test/Library/Caches/ghost.bin",
            trashedPath: nil,  // dry-run item — cannot be restored
            sizeBytes: 10,
            reason: "Test",
            riskLevel: .safe
        )

        await vm.restoreItem(item)

        XCTAssertNil(vm.restoringItemID)
        let message = vm.errorMessage
        XCTAssertNotNil(message)
        XCTAssertTrue(message?.contains("ghost.bin") == true, message ?? "nil")
    }

    func testPermanentlyDeletedItemHasNoTrashHintAndRestoreSaysWhy() async throws {
        let item = CleanupItem(originalPath: "/Users/test/.npm/_cacache", trashedPath: nil, sizeBytes: 1024,
                               reason: "Test", riskLevel: .safe, route: .permanent)
        let record = CleanupTransaction(profileName: "test", isDryRun: false, items: [item])
        try store.save(record)
        let vm = HistoryViewModel(store: store, itemExists: { _ in true })

        await vm.refreshTrashPresence()
        await vm.restoreItem(item)

        XCTAssertFalse(vm.showsTrashHint(for: record))
        XCTAssertEqual(vm.errorMessage, "Cannot restore — Deleted permanently: /Users/test/.npm/_cacache")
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
        let vm = HistoryViewModel(store: store, itemExists: { $0 == "/fake/.Trash/a" })

        await vm.refreshTrashPresence()

        let record = try XCTUnwrap(vm.transactions.first)
        XCTAssertTrue(vm.showsTrashHint(for: record))
    }

    func testTrashHintHiddenOnceTrashIsEmptiedOrItemsRestored() async throws {
        try store.save(makeTrashedTransaction(trashedPaths: ["/fake/.Trash/a", nil]))
        let vm = HistoryViewModel(store: store, itemExists: { _ in false })

        await vm.refreshTrashPresence()

        let record = try XCTUnwrap(vm.transactions.first)
        XCTAssertFalse(vm.showsTrashHint(for: record))
    }

    func testTrashHintHiddenBeforeTheExistenceCheckLands() throws {
        try store.save(makeTrashedTransaction(trashedPaths: ["/fake/.Trash/a"]))
        let vm = HistoryViewModel(store: store, itemExists: { _ in true })

        let record = try XCTUnwrap(vm.transactions.first)
        XCTAssertFalse(vm.showsTrashHint(for: record))
    }

    func testIDsWithItemsInTrashChecksEveryRecordSeparately() {
        let kept = makeTrashedTransaction(trashedPaths: ["/fake/.Trash/kept"])
        let emptied = makeTrashedTransaction(trashedPaths: ["/fake/.Trash/emptied"])
        let dryRun = makeTrashedTransaction(trashedPaths: [nil])

        let ids = HistoryViewModel.idsWithItemsInTrash([kept, emptied, dryRun]) { $0 == "/fake/.Trash/kept" }

        XCTAssertEqual(ids, [kept.id])
    }

    func testTrashHintStaysWhenTheTrashIsUnreadable() async throws {
        try store.save(makeTrashedTransaction(trashedPaths: ["/fake/.Trash/a"]))
        let vm = HistoryViewModel(store: store, itemExists: { _ in HistoryViewModel.countsAsPresent(lstatErrno: EPERM) })

        await vm.refreshTrashPresence()

        let record = try XCTUnwrap(vm.transactions.first)
        XCTAssertTrue(vm.showsTrashHint(for: record))
    }

    func testOnlyMissingEntryErrnosCountAsGone() {
        XCTAssertTrue(HistoryViewModel.countsAsPresent(lstatErrno: EPERM))
        XCTAssertTrue(HistoryViewModel.countsAsPresent(lstatErrno: EACCES))
        XCTAssertFalse(HistoryViewModel.countsAsPresent(lstatErrno: ENOENT))
        XCTAssertFalse(HistoryViewModel.countsAsPresent(lstatErrno: ENOTDIR))
    }

    func testItemExistsWithoutFollowingLinksOnRealPaths() throws {
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        let file = storeDir.appending(path: "present.txt")
        try Data("x".utf8).write(to: file)
        let dangling = storeDir.appending(path: "dangling")
        try FileManager.default.createSymbolicLink(atPath: dangling.path, withDestinationPath: "/nonexistent-\(UUID())")

        XCTAssertTrue(HistoryViewModel.itemExistsWithoutFollowingLinks(file.path))
        XCTAssertTrue(HistoryViewModel.itemExistsWithoutFollowingLinks(dangling.path), "the link itself is still in the Trash")
        XCTAssertFalse(HistoryViewModel.itemExistsWithoutFollowingLinks(storeDir.appending(path: "missing").path))
        XCTAssertFalse(HistoryViewModel.itemExistsWithoutFollowingLinks(storeDir.appending(path: "no-dir/missing").path))
        XCTAssertFalse(HistoryViewModel.itemExistsWithoutFollowingLinks(file.appending(path: "child").path))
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
