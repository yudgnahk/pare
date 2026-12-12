import Foundation
import PareCore

@MainActor
final class HistoryViewModel: ObservableObject {
    @Published private(set) var transactions: [CleanupTransaction] = []
    @Published private(set) var restoringItemID: String? = nil
    @Published var errorMessage: String? = nil
    /// Records with at least one trashed item still on disk; empty until the first check lands.
    @Published private(set) var transactionIDsWithItemsInTrash: Set<UUID> = []

    private let store: CleanupTransactionStore
    private let engine: CleanupEngine
    private let itemExists: @Sendable (String) -> Bool
    private var trashPresenceTask: Task<Void, Never>?

    init(
        store: CleanupTransactionStore = .shared,
        engine: CleanupEngine = CleanupEngine(),
        itemExists: @escaping @Sendable (String) -> Bool = { HistoryViewModel.itemExistsWithoutFollowingLinks($0) }
    ) {
        self.store = store
        self.engine = engine
        self.itemExists = itemExists
        load()
    }

    var ledger: CleanupLedger {
        CleanupLedger(transactions: transactions, now: Date())
    }

    /// The empty-the-Trash hint is stale once every item was restored or the Trash was emptied.
    func showsTrashHint(for transaction: CleanupTransaction) -> Bool {
        transactionIDsWithItemsInTrash.contains(transaction.id)
    }

    /// Checks the records' trashed paths off the main thread and publishes the result.
    func refreshTrashPresence() async {
        let records = transactions
        let exists = itemExists
        let present = await Task.detached(priority: .utility) {
            Self.idsWithItemsInTrash(records, exists: exists)
        }.value
        guard !Task.isCancelled else { return }
        transactionIDsWithItemsInTrash = present
    }

    nonisolated static func idsWithItemsInTrash(
        _ records: [CleanupTransaction],
        exists: (String) -> Bool
    ) -> Set<UUID> {
        Set(records.filter { record in
            record.items.contains { item in item.trashedPath.map(exists) ?? false }
        }.map(\.id))
    }

    nonisolated static func itemExistsWithoutFollowingLinks(_ path: String) -> Bool {
        var info = stat()
        if lstat(path, &info) == 0 { return true }
        return countsAsPresent(lstatErrno: errno)
    }

    /// Only "no such entry" means gone; EPERM (an unreadable Trash without Full Disk Access) keeps the hint.
    nonisolated static func countsAsPresent(lstatErrno: Int32) -> Bool {
        lstatErrno != ENOENT && lstatErrno != ENOTDIR
    }

    private func scheduleTrashPresenceRefresh() {
        trashPresenceTask?.cancel()
        trashPresenceTask = Task { [weak self] in await self?.refreshTrashPresence() }
    }

    #if DEBUG
    /// Snapshot renderer pins fixture records so `load()` on appear doesn't read real history.
    private var snapshotTransactions: [CleanupTransaction]?

    func applySnapshotTransactions(_ fixtures: [CleanupTransaction]) {
        snapshotTransactions = fixtures
        transactions = fixtures
        transactionIDsWithItemsInTrash = Set(fixtures.map(\.id))
    }
    #endif

    func load() {
        #if DEBUG
        if let snapshotTransactions {
            transactions = snapshotTransactions
            return
        }
        #endif
        transactions = (try? store.loadAll()) ?? []
        scheduleTrashPresenceRefresh()
    }

    func restoreItem(_ item: CleanupItem) async {
        restoringItemID = item.originalPath
        do {
            try await engine.restoreItem(item)
            scheduleTrashPresenceRefresh()
        } catch {
            // Undo honesty (R0.7): surface the real failure reason, never swallow it.
            errorMessage = error.localizedDescription
        }
        restoringItemID = nil
    }

    /// Deletes every record; on failure keeps the list and shows a message without the store path.
    func clearAll() {
        do {
            try store.deleteAll()
            transactions = []
            trashPresenceTask?.cancel()
            transactionIDsWithItemsInTrash = []
        } catch {
            NSLog("Clearing cleanup history failed: \(error.localizedDescription)")
            errorMessage = "Could not clear cleanup history. Some records may remain; try again."
        }
    }

    func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    func formattedBytes(_ bytes: Int64) -> String {
        ScanReportPresenter.formatBytes(bytes)
    }
}
