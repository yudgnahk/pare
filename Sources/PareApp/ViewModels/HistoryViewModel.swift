import Foundation
import PareCore

@MainActor
final class HistoryViewModel: ObservableObject {
    @Published private(set) var transactions: [CleanupTransaction] = []
    /// The record a restore is running for; every other restore waits for it.
    @Published private(set) var restoringRecordID: UUID?
    /// How each record's last restore went, until the next one.
    @Published private(set) var restoreReports: [UUID: RestoreReport] = [:]
    @Published var errorMessage: String? = nil
    /// Records with at least one trashed item still on disk; empty until the first check lands.
    @Published private(set) var transactionIDsWithItemsInTrash: Set<UUID> = []

    /// Trashed paths that are gone, so their rows offer no Restore; empty until the first check lands.
    @Published private(set) var goneTrashPaths: Set<String> = []

    private let store: CleanupTransactionStore
    private let engine: CleanupEngine
    private let itemExists: @Sendable (String) -> Bool
    private var trashPresenceTask: Task<Void, Never>?

    init(
        store: CleanupTransactionStore = .shared,
        engine: CleanupEngine? = nil,
        itemExists: @escaping @Sendable (String) -> Bool = { HistoryViewModel.itemExistsWithoutFollowingLinks($0) }
    ) {
        self.store = store
        // The same store, or restored items would be marked in another history.
        self.engine = engine ?? CleanupEngine(store: store)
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
        let (present, gone) = await Task.detached(priority: .utility) {
            let gone = Self.goneTrashPaths(in: records, exists: exists)
            return (Self.idsWithItemsInTrash(records) { !gone.contains($0) }, gone)
        }.value
        guard !Task.isCancelled else { return }
        transactionIDsWithItemsInTrash = present
        goneTrashPaths = gone
    }

    nonisolated static func idsWithItemsInTrash(
        _ records: [CleanupTransaction],
        exists: (String) -> Bool
    ) -> Set<UUID> {
        Set(records.filter { record in
            record.items.contains { item in item.trashedPath.map(exists) ?? false }
        }.map(\.id))
    }

    nonisolated static func goneTrashPaths(in records: [CleanupTransaction], exists: (String) -> Bool) -> Set<String> {
        Set(records.flatMap(\.items).compactMap(\.trashedPath).filter { !exists($0) })
    }

    /// An unreadable Trash (no Full Disk Access) counts as holding the item.
    nonisolated static func itemExistsWithoutFollowingLinks(_ path: String) -> Bool {
        EntryPresence(path: path) != .missing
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

    func restoreItem(_ item: CleanupItem, in record: CleanupTransaction) async {
        await restore(CleanupUndoPlan.only(item, in: record))
    }

    /// Everything in the record that is not back yet; a second call retries what stayed.
    func restoreAll(in record: CleanupTransaction) async {
        await restore(CleanupUndoPlan.restorable(in: record))
    }

    private func restore(_ plan: CleanupTransaction?) async {
        guard restoringRecordID == nil, let plan else { return }
        restoringRecordID = plan.id
        let result = await engine.restore(transaction: plan)
        let report = RestoreReport(result: result)
        restoreReports[plan.id] = report
        transactions = transactions.map { $0.id == plan.id ? result.record : $0 }
        if report.recordSaveFailed { errorMessage = RestoreReport.saveFailed }
        restoringRecordID = nil
        scheduleTrashPresenceRefresh()
    }

    /// Deletes every record; on failure keeps the list and shows a message without the store path.
    func clearAll() {
        do {
            try store.deleteAll()
            transactions = []
            trashPresenceTask?.cancel()
            transactionIDsWithItemsInTrash = []
            restoreReports = [:]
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
