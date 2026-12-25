import Foundation
import PareCore

/// Whose clean it is; each owner has a task screen of its own and never shows the other's result.
enum CleanOwner: String, Equatable, Sendable {
    /// The Smart Scan selection.
    case selected
    /// The Disk Analyzer's tray.
    case diskReview
}

/// Drives one cleanup against `CleanupEngine`: clean, done, undo.
@MainActor
final class CleanupCoordinator: ObservableObject {
    enum CleanupState: Equatable {
        case idle
        case cleaning
        case done(bytesFreed: Int64, skippedCount: Int)
        case undoing
        case undone(restoredCount: Int, failedCount: Int)
        case error(String)
    }

    @Published private(set) var state: CleanupState = .idle
    @Published private(set) var transactionSaveError: String?
    @Published private(set) var lastResult: CleanupResult?
    /// Freed, trashed and unfinished parts of the last cleanup, for the Result.
    @Published private(set) var lastOutcome: CleanupOutcome?

    /// What the last Undo left behind, for the Result.
    @Published private(set) var undoReport: RestoreReport?
    /// Who asked for the clean that runs or ran last; set before `state`, so no feed sees a clean without its owner.
    @Published private(set) var owner: CleanOwner?
    /// Goes up with every clean that starts; a screen keeps the number to know the result and the Undo are still its own.
    @Published private(set) var cleanSerial = 0

    /// Run after every cleanup or undo; each screen sharing this coordinator registers one.
    private var completionHandlers: [() -> Void] = []

    /// What Undo would still bring back; nil when nothing from the last cleanup is restorable.
    private var undoTransaction: CleanupTransaction?
    private let engine: CleanupEngine
    /// Asked before a clean or an Undo starts; nil means go.
    var busyCheck: BusyCheck = { nil }
    /// Decides both what screens announce and what the engine is asked to do.
    let router: CleanupRouter

    /// Engine is injectable so tests can pass one backed by a temp-directory store.
    init(engine: CleanupEngine = CleanupEngine(), router: CleanupRouter = CleanupRouter()) {
        self.engine = engine
        self.router = router
    }

    var isCleaning: Bool {
        if case .cleaning = state { return true }
        return false
    }

    var isUndoing: Bool {
        if case .undoing = state { return true }
        return false
    }

    /// Estimated vs measured reclaim for the last real cleanup; nil when nothing was cleaned.
    var lastReclaim: ReclaimSummary? {
        lastResult?.transaction.map(ReclaimSummary.init(transaction:))
    }

    var canUndo: Bool { undoTransaction != nil }

    func addCompletionHandler(_ handler: @escaping () -> Void) {
        completionHandlers = completionHandlers + [handler]
    }

    // MARK: - Lifecycle

    /// Cleans exactly the findings the owner's Review froze; `reportOnly` is from the scan that Review was made from.
    func confirm(_ kind: CleanOwner, reportOnly: ReportOnlyHolders, findings: [ScanFinding]) {
        // Checked again here: a task may have started while the Review was open.
        guard !isCleaning, !isUndoing, busyCheck() == nil else { return }
        cleanSerial += 1
        owner = kind
        state = .cleaning
        lastResult = nil
        lastOutcome = nil
        undoTransaction = nil
        undoReport = nil
        transactionSaveError = nil

        let permanently = router.deletesCachesPermanently
        Task(priority: .userInitiated) {
            do {
                let result = try await engine.clean(
                    findings: findings, reportOnly: reportOnly, profileName: "all", deletesCachesPermanently: permanently
                )
                undoTransaction = result.transaction.flatMap(CleanupUndoPlan.restorable(in:))
                lastResult = result
                lastOutcome = CleanupOutcome(result: result)
                transactionSaveError = result.transactionSaveError
                state = .done(
                    bytesFreed: result.totalBytesFreed,
                    skippedCount: result.skipped.count
                )
                notifyCompletion()
            } catch {
                state = .error(error.localizedDescription)
            }
        }
    }

    func undoLastCleanup() {
        guard !isCleaning, !isUndoing, busyCheck() == nil, let tx = undoTransaction else { return }
        state = .undoing

        Task(priority: .userInitiated) {
            let result = await engine.restore(transaction: tx)
            let retryable = result.failed.filter(\.canRetry).map(\.path)
            undoTransaction = CleanupUndoPlan.remaining(in: tx, failedPaths: Set(retryable))
            undoReport = RestoreReport(result: result)
            // A failed restore must never look like success.
            state = .undone(restoredCount: result.restored.count, failedCount: result.failed.count)
            notifyCompletion()
        }
    }

    func dismissResult() {
        state = .idle
    }

    #if DEBUG
    /// Lets the snapshot renderer show result states without touching the filesystem.
    func applySnapshotState(
        _ snapshot: CleanupState, outcome: CleanupOutcome? = nil, undo: CleanupTransaction? = nil,
        owner: CleanOwner? = nil
    ) {
        if let owner { self.owner = owner }
        state = snapshot
        undoTransaction = undo
        lastOutcome = outcome
    }
    #endif

    private func notifyCompletion() {
        completionHandlers.forEach { $0() }
    }
}
