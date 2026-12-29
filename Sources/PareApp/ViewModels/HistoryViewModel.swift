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
    /// "Clear all cleanup history?" is open.
    @Published private(set) var isConfirmingClear = false
    /// Records with at least one trashed item still on disk; empty until the first check lands.
    @Published private(set) var transactionIDsWithItemsInTrash: Set<UUID> = []

    /// Where each trashed item is now, by the whole item: two records can name the same path in the Trash.
    @Published private(set) var itemPlaces: [CleanupItem: TrashedItemPlace] = [:]

    private let store: CleanupTransactionStore
    private let engine: CleanupEngine
    private let placeOf: @Sendable (CleanupItem) -> TrashedItemPlace?
    private var trashPresenceTask: Task<Void, Never>?
    /// Asked before a restore or a clear starts; nil means go.
    var busyCheck: BusyCheck = { nil }
    /// Told when a button here put something back; an Undo of a task tells its own screen.
    var onRestored: () -> Void = {}

    init(
        store: CleanupTransactionStore = .shared,
        engine: CleanupEngine? = nil,
        placeOf: @escaping @Sendable (CleanupItem) -> TrashedItemPlace? = { $0.place() }
    ) {
        self.store = store
        // The same store, or restored items would be marked in another history.
        self.engine = engine ?? CleanupEngine(store: store)
        self.placeOf = placeOf
        load()
    }

    var ledger: CleanupLedger {
        CleanupLedger(transactions: transactions, now: Date())
    }

    /// The empty-the-Trash hint is stale once every item was restored or the Trash was emptied.
    func showsTrashHint(for transaction: CleanupTransaction) -> Bool {
        transactionIDsWithItemsInTrash.contains(transaction.id)
    }

    /// Looks for the records' trashed items off the main thread and publishes the result.
    func refreshTrashPresence() async {
        let records = transactions
        let placeOf = self.placeOf
        let places = await Task.detached(priority: .utility) { Self.places(in: records, placeOf: placeOf) }.value
        guard !Task.isCancelled else { return }
        transactionIDsWithItemsInTrash = Self.idsWithItemsInTrash(records, places: places)
        itemPlaces = places
    }

    /// An unreadable Trash (no Full Disk Access) counts as holding the item.
    nonisolated static func idsWithItemsInTrash(
        _ records: [CleanupTransaction],
        places: [CleanupItem: TrashedItemPlace]
    ) -> Set<UUID> {
        Set(records.filter { record in
            record.items.contains { places[$0] == .inTrash || places[$0] == .unreadable }
        }.map(\.id))
    }

    nonisolated static func places(
        in records: [CleanupTransaction],
        placeOf: (CleanupItem) -> TrashedItemPlace?
    ) -> [CleanupItem: TrashedItemPlace] {
        Dictionary(
            records.flatMap(\.items).compactMap { item in placeOf(item).map { (item, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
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
        if let running = busyCheck() {
            errorMessage = TaskBusyText.waiting(for: running)
            return
        }
        let report = await run(plan)
        if report.recordSaveFailed { errorMessage = RestoreReport.saveFailed }
        if report.restoredCount > 0 { onRestored() }
    }

    /// The one restore of the app: History's buttons and the Undo of a task both end here.
    private func run(_ plan: CleanupTransaction) async -> RestoreReport {
        restoringRecordID = plan.id
        let result = await engine.restore(transaction: plan)
        let report = RestoreReport(result: result)
        restoreReports[plan.id] = report
        transactions = transactions.map { $0.id == plan.id ? $0.takingRestoreMarks(from: result.record) : $0 }
        restoringRecordID = nil
        scheduleTrashPresenceRefresh()
        return report
    }

    /// Undo of a task that holds the Progress slot itself, so its own busy check has already passed.
    func restoreForTask(recordID: UUID, onlyPaths: Set<String>?) async -> RecordRestore {
        guard restoringRecordID == nil else { return .unreadable }
        let record: CleanupTransaction?
        do {
            record = try store.load(id: recordID)
        } catch {
            NSLog("Reading an undo record failed: \(error.localizedDescription)")
            return .unreadable
        }
        guard let record else { return .unreadable }
        let back = record.items.filter { $0.restoredAt != nil }.map(\.originalPath)
        guard let all = CleanupUndoPlan.restorable(in: record) else { return .nothingLeft(alreadyBack: back) }
        let plan = onlyPaths.map { CleanupUndoPlan.remaining(in: all, failedPaths: $0) } ?? all
        guard let plan else { return .nothingLeft(alreadyBack: back) }
        return .report(await run(plan), alreadyBack: back)
    }

    // MARK: - Clear

    /// Opens the question; nothing is deleted before `confirmClear()`.
    func requestClear() {
        guard !transactions.isEmpty, !refusesClear() else { return }
        isConfirmingClear = true
    }

    func cancelClear() {
        guard isConfirmingClear else { return }
        isConfirmingClear = false
    }

    func confirmClear() {
        guard isConfirmingClear else { return }
        isConfirmingClear = false
        guard !refusesClear() else { return }
        clearAll()
    }

    /// The records are what a running clean or restore writes and reads.
    private func refusesClear() -> Bool {
        guard let running = busyCheck() ?? restoringLabel else { return false }
        errorMessage = TaskBusyText.waiting(for: running)
        return true
    }

    /// Nil when no restore runs.
    var restoringLabel: String? { restoringRecordID == nil ? nil : OutsideWork.restoring }

    /// Deletes every record; on failure keeps the list and shows a message without the store path.
    private func clearAll() {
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
        AppDateFormat.dayAndTime(date)
    }

    func formattedBytes(_ bytes: Int64) -> String {
        ScanReportPresenter.formatBytes(bytes)
    }
}
