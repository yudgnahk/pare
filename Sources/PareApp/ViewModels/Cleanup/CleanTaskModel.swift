import Combine
import Foundation
import PareCore

/// One owner's clean on its task screen: a frozen Review, then the shared coordinator's clean and Undo while they are this flow's.
@MainActor
final class CleanTaskModel: ObservableObject, TaskFlow {
    enum Stage {
        case idle
        case review(CleanReview)
        case cleaning
        /// The Undo of this flow's clean; a Result follows.
        case undoing
        case result(CleanTaskResult)
    }

    /// Clean the Rest on a Result: ready, waiting for the scan after the clean, or without one.
    enum RestOffer: Equatable {
        case ready
        case waiting(String)
        case scanAgain
    }

    /// One value for the whole flow, so a step never publishes two statuses.
    @Published private(set) var stage: Stage = .idle
    let cleanup: CleanupCoordinator
    let scan: ScanDashboardViewModel
    let source: CleanSource
    /// The coordinator's count of the clean this flow started; nil when its result and Undo belong to someone else.
    private(set) var ownedSerial: Int?
    /// Excluded while the Review is open, so looking again names them as excluded.
    private var excludedSince: [String] = []
    /// The risk each path of the running clean was reviewed at.
    private var cleanedRisks: [String: RiskLevel] = [:]
    /// The scan's `resultsSerial` when the Result was made; only later results are newer than the clean.
    private var resultsSeenAtResult = 0
    private var subscriptions: Set<AnyCancellable> = []

    /// The Smart Scan clean.
    convenience init(cleanup: CleanupCoordinator, scan: ScanDashboardViewModel) {
        self.init(cleanup: cleanup, scan: scan, source: .selection(of: scan))
    }

    /// The clean of the Disk Analyzer's tray.
    convenience init(cleanup: CleanupCoordinator, scan: ScanDashboardViewModel, tray disk: DiskAnalyzerViewModel) {
        self.init(cleanup: cleanup, scan: scan, source: .tray(of: disk, scan: scan, router: cleanup.router))
    }

    init(cleanup: CleanupCoordinator, scan: ScanDashboardViewModel, source: CleanSource) {
        self.cleanup = cleanup
        self.scan = scan
        self.source = source
        cleanup.$cleanSerial.dropFirst()
            .sink { [weak self] in self?.cleanStarted(serial: $0) }
            .store(in: &subscriptions)
        cleanup.$state.dropFirst()
            .sink { [weak self] in self?.follow($0) }
            .store(in: &subscriptions)
        // What blocks the start is not published here, so the screen is told when it may have changed.
        scan.$state.map { _ in () }.merge(with: scan.$isLabelingCacheActivity.map { _ in () }).dropFirst(2)
            .sink { [weak self] _ in self?.waitingMayHaveChanged() }
            .store(in: &subscriptions)
        // New rows under an open Review: `state` is set last, so the results are already in place.
        scan.$state.dropFirst().filter { $0 == .success }
            .sink { [weak self] _ in self?.refreshReview() }
            .store(in: &subscriptions)
        // Chained: both cleans listen to the one scan.
        let earlier = scan.onActivityLabelsApplied
        scan.onActivityLabelsApplied = { [weak self] in
            earlier()
            self?.refreshReview()
        }
    }

    var owner: CleanOwner { source.owner }

    var review: CleanReview? {
        if case .review(let review) = stage { return review }
        return nil
    }

    var result: CleanTaskResult? {
        if case .result(let result) = stage { return result }
        return nil
    }

    var phase: TaskPhase? { Self.status(of: stage)?.phase }

    var isUndoing: Bool {
        if case .undoing = stage { return true }
        return false
    }

    // MARK: - Status

    /// Built from the sent value: `@Published` sends before the property changes.
    var taskStatus: AnyPublisher<TaskStatus?, Never> {
        $stage.map { [owner] in Self.status(of: $0, owner: owner) }.removeDuplicates().eraseToAnyPublisher()
    }

    static func status(of stage: Stage, owner: CleanOwner = .selected) -> TaskStatus? {
        switch stage {
        case .idle: return nil
        case .review(let review): return CleanTaskText.reviewStatus(isRest: review.isRest, owner: owner)
        case .cleaning: return progressStatus(isUndoing: false, owner: owner)
        case .undoing: return progressStatus(isUndoing: true, owner: owner)
        case .result(let result): return CleanTaskText.resultStatus(result, owner: owner)
        }
    }

    private static func progressStatus(isUndoing: Bool, owner: CleanOwner) -> TaskStatus {
        var status = CleanTaskText.progressStatus(isUndoing: isUndoing, owner: owner)
        status.quitNotice = CleanTaskText.quitNotice(isUndoing: isUndoing)
        return status
    }

    /// What keeps the clean, or the Undo of a Result, from starting now; this flow's own work is never named.
    var waitingFor: String? {
        switch stage {
        case .idle, .cleaning, .undoing: return nil
        case .review: return scanWait ?? coordinatorWait
        case .result: return coordinatorWait
        }
    }

    /// The coordinator's own state first: it is busy before any task center says so.
    private var coordinatorWait: String? {
        PageActivity.cleanup(cleanup.state)?.label ?? cleanup.busyCheck()
    }

    /// The footer's line for `waitingFor`; a source may have its own words for a running scan.
    var waitingNote: String? {
        if case .review = stage, scan.state == .scanning, let words = source.scanWaitNote { return words }
        return waitingFor.map(TaskBusyText.waiting(for:))
    }

    private var scanWait: String? {
        if scan.state == .scanning { return PageActivity.scanning.label }
        return scan.isLabelingCacheActivity ? CleanTaskText.checkingActivity : nil
    }

    // MARK: - Review

    /// False when no clean may be asked for now; other tasks need not be idle to look at a Review.
    @discardableResult
    func open() -> Bool {
        guard case .idle = stage, !cleanup.isCleaning, !cleanup.isUndoing, let review = source.makeReview(),
              // A Review that opens with nothing to clean still says what left it.
              !review.isEmpty || !review.leftOut.isEmpty
        else { return false }
        excludedSince = []
        stage = .review(review)
        return true
    }

    /// Takes out every row that changed for the worse since the Review opened, and shows a newer scan's sizes.
    func refreshReview() {
        guard case .review(let shown) = stage else { return }
        let review = refreshed(shown)
        if review.findings.count != shown.findings.count || review.totals != shown.totals { stage = .review(review) }
    }

    /// Why a scan asked for on another page may not start now; nil lets it run.
    var scanRefusal: String? {
        switch stage {
        case .idle, .result: return nil
        case .review: return CleanTaskText.scanWaitsForReview
        case .cleaning, .undoing: return CleanTaskText.scanWaitsForClean
        }
    }

    /// For paths added to the exclusion list, wherever that happened.
    func applyExclusions(of paths: [String]) {
        guard case .review = stage, !paths.isEmpty else { return }
        excludedSince = excludedSince + paths
        refreshReview()
    }

    private func refreshed(_ review: CleanReview) -> CleanReview {
        source.lookAgain(review, excludedSince)
    }

    /// Hands the engine the frozen list, unless looking again took a row out: then the Review shows what is left.
    func start() {
        guard case .review(let shown) = stage else { return }
        switch scan.state {
        case .idle where source.closesWithoutResults: return close()
        case .scanning: return waitingMayHaveChanged()
        case .idle, .success: break
        }
        guard waitingFor == nil else { return waitingMayHaveChanged() }
        let review = refreshed(shown)
        guard review.findings.count == shown.findings.count else { return stage = .review(review) }
        guard !review.isEmpty else { return }
        let before = cleanup.cleanSerial
        cleanup.confirm(owner, findings: review.findings)
        // The coordinator asked the busy check again; a refused start keeps the Review.
        guard cleanup.cleanSerial != before else { return waitingMayHaveChanged() }
        excludedSince = []
        cleanedRisks = Dictionary(review.findings.map { ($0.path, $0.riskLevel) }, uniquingKeysWith: { first, _ in first })
        ownedSerial = cleanup.cleanSerial
        stage = .cleaning
    }

    private func close() {
        excludedSince = []
        stage = .idle
    }

    // MARK: - Clean the Rest

    /// Nil when the Result has nothing a second try could take, or is no longer this flow's clean.
    var restOffer: RestOffer? {
        guard let makeRest = source.makeRestReview, let result, case .cleaned = result.kind, !result.kept.isEmpty,
              let owned = ownedSerial, owned == cleanup.cleanSerial
        else { return nil }
        if let wait = scanWait { return .waiting(wait) }
        // Rows from before the clean are never used: they may list what it removed.
        guard scan.resultsSerial > resultsSeenAtResult, let review = makeRest(result.kept)
        else { return .scanAgain }
        return review.isEmpty && review.leftOut.isEmpty ? nil : .ready
    }

    /// Replaces the Result with a Review of what it kept; cleans nothing and changes no tick.
    func openRest() {
        guard restOffer == .ready, let result, let review = source.makeRestReview?(result.kept)
        else { return waitingMayHaveChanged() }
        // As Done does: the first clean's Undo stays in History.
        ownedSerial = nil
        excludedSince = []
        if Self.resultKind(in: cleanup) != nil { cleanup.dismissResult() }
        stage = .review(review)
    }

    // MARK: - Result

    /// Restores what this flow's clean moved to the Trash; never another clean's.
    func undo() {
        guard case .result(let result) = stage, result.canUndo, ownedSerial == cleanup.cleanSerial, cleanup.canUndo
        else { return }
        cleanup.undoLastCleanup()
        if !cleanup.isUndoing { waitingMayHaveChanged() }
    }

    /// Cancel in Review, Done in Result; a clean or an Undo in Progress stays.
    func leaveTask() {
        switch stage {
        case .idle, .cleaning, .undoing: return
        case .review: close()
        case .result:
            let isOwner = ownedSerial != nil
            ownedSerial = nil
            stage = .idle
            // The other page's result is not this flow's to close.
            if isOwner, Self.resultKind(in: cleanup) != nil { cleanup.dismissResult() }
        }
    }

    // MARK: - Following the coordinator

    /// Another clean started: the coordinator now holds its Undo, so this Result keeps its words and loses the button.
    private func cleanStarted(serial: Int) {
        guard let owned = ownedSerial, owned != serial else { return }
        ownedSerial = nil
        guard case .result(let result) = stage, result.canUndo else { return }
        var kept = result
        kept.canUndo = false
        stage = .result(kept)
    }

    /// `state` is the sent value; everything else the coordinator sets before it.
    private func follow(_ state: CleanupCoordinator.CleanupState) {
        guard ownedSerial != nil else { return waitingMayHaveChanged() }
        switch state {
        case .idle, .cleaning: waitingMayHaveChanged()
        case .undoing: stage = .undoing
        case .done, .undone, .error:
            let kind = CleanTaskResult.kind(of: state, outcome: cleanup.lastOutcome, undoReport: cleanup.undoReport)
            if let kind { stage = .result(makeResult(kind)) }
        }
    }

    private func makeResult(_ kind: CleanTaskResult.Kind) -> CleanTaskResult {
        switch kind {
        case .cleaned:
            resultsSeenAtResult = scan.resultsSerial
            return CleanTaskResult(
                kind: kind, reclaim: cleanup.lastReclaim, historySaveFailed: cleanup.transactionSaveError != nil,
                canUndo: cleanup.canUndo,
                kept: CleanTaskResult.kept(in: cleanup.lastResult?.skipped ?? [], risks: cleanedRisks)
            )
        case .undone: return CleanTaskResult(kind: kind, canUndo: cleanup.canUndo)
        case .failed: return CleanTaskResult(kind: kind)
        }
    }

    private static func resultKind(in cleanup: CleanupCoordinator) -> CleanTaskResult.Kind? {
        CleanTaskResult.kind(of: cleanup.state, outcome: cleanup.lastOutcome, undoReport: cleanup.undoReport)
    }

    #if DEBUG
    /// Lets snapshots and wiring tests show a stage without an engine run; `ownsClean` makes a Result this flow's own.
    func applySnapshotStage(_ stage: Stage, ownsClean: Bool = false) {
        if ownsClean {
            ownedSerial = cleanup.cleanSerial
            resultsSeenAtResult = scan.resultsSerial
        }
        self.stage = stage
    }
    #endif

    private func waitingMayHaveChanged() {
        switch stage {
        case .idle, .cleaning, .undoing: return
        case .review, .result: objectWillChange.send()
        }
    }
}
