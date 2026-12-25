import Foundation
import PareCore

/// Which cleanup confirmation sheet is pending.
enum PendingCleanup: String, Identifiable, Equatable {
    case quick
    case deep
    case selected
    /// Disk Analyzer tray; distinct from `.selected` so neither screen can confirm the other's request.
    case diskReview

    var id: String { rawValue }

    /// Whether Smart Scan's dashboard owns this request (confirms it with its own findings).
    var isSmartScan: Bool { self != .diskReview }
}

/// Drives one cleanup against `CleanupEngine`: confirm, clean, done, undo.
@MainActor
final class CleanupCoordinator: ObservableObject {
    enum CleanupState: Equatable {
        case idle
        case confirming
        case cleaning
        case done(bytesFreed: Int64, skippedCount: Int)
        case undoing
        case undone(restoredCount: Int, failedCount: Int)
        case error(String)
    }

    /// Non-nil drives the confirmation sheet (`.sheet(item:)`).
    @Published var pending: PendingCleanup?
    @Published private(set) var state: CleanupState = .idle
    @Published private(set) var transactionSaveError: String?
    @Published private(set) var lastResult: CleanupResult?
    /// Freed, trashed and unfinished parts of the last cleanup, for the result card.
    @Published private(set) var lastOutcome: CleanupOutcome?
    /// One line replacing the skip rows a shared symlinked ancestor (e.g. home) blocked.
    @Published private(set) var symlinkSkipExplanation: String?

    /// What the last Undo left behind, for the banner.
    @Published private(set) var undoReport: RestoreReport?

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

    /// True while a result card, undo state or error is on screen.
    var hasResultToShow: Bool {
        switch state {
        case .idle, .confirming: return false
        case .cleaning, .done, .undoing, .undone, .error: return true
        }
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

    func request(_ kind: PendingCleanup) {
        guard !isCleaning, !isUndoing, busyCheck() == nil else { return }
        pending = kind
        state = .confirming
    }

    func cancelPending() {
        pending = nil
        if state == .confirming {
            state = .idle
        }
    }

    /// Runs the pending cleanup with the findings the owner resolved for it.
    func confirm(_ kind: PendingCleanup, findings: [ScanFinding]) {
        // Checked again here: a task may have started while the confirmation was open.
        guard !isCleaning, !isUndoing, busyCheck() == nil else { return }
        pending = nil
        state = .cleaning
        lastResult = nil
        lastOutcome = nil
        undoTransaction = nil
        undoReport = nil
        symlinkSkipExplanation = nil
        transactionSaveError = nil

        let permanently = router.deletesCachesPermanently
        Task(priority: .userInitiated) {
            do {
                let result: CleanupResult
                switch kind {
                case .quick:
                    result = try await engine.quickClean(
                        findings: findings, profileName: "all", deletesCachesPermanently: permanently
                    )
                case .deep:
                    result = try await engine.deepClean(
                        findings: findings,
                        profileName: "all",
                        confirmed: true,
                        deletesCachesPermanently: permanently
                    )
                case .selected, .diskReview:
                    result = try await engine.clean(
                        findings: findings, profileName: "all", deletesCachesPermanently: permanently
                    )
                }
                undoTransaction = result.transaction.flatMap(CleanupUndoPlan.restorable(in:))
                lastResult = result
                lastOutcome = CleanupOutcome(result: result)
                symlinkSkipExplanation = SymlinkSkipSummary.message(for: result.skipped)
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
    func applySnapshotState(_ snapshot: CleanupState, outcome: CleanupOutcome? = nil, undo: CleanupTransaction? = nil) {
        state = snapshot
        undoTransaction = undo
        lastOutcome = outcome
    }
    #endif

    private func notifyCompletion() {
        completionHandlers.forEach { $0() }
    }
}
