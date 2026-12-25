import Foundation
import SwiftUI
import PareCore

@MainActor
final class HomebrewManagerViewModel: ObservableObject {

    enum Tab: String, CaseIterable {
        case formulae = "Formulae"
        case casks = "Casks"
        case outdated = "Outdated"
        case migrate = "Migrate"
    }

    typealias FormulaSortField = BrewListFiltering.FormulaSortField

    enum OperationState {
        case idle
        case running(label: String)
        case succeeded
        case partiallySucceeded
        case stopped
        case failed(String)
    }

    // MARK: - Published

    @Published var selectedTab: Tab = .formulae
    @Published var loadState: LoadState = .idle
    @Published var formulae: [BrewFormula] = []
    @Published var casks: [BrewCask] = []
    @Published var outdated: [BrewOutdatedPackage] = []
    @Published var migrationCandidates: [MigrationCandidate] = []
    /// Migration candidates load after the main inventory (needs the app scan);
    /// tracked separately so Migrate shows a real loading state, not a false empty.
    @Published private(set) var isLoadingMigrationCandidates = false
    @Published var searchText = ""
    @Published var showAllFormulae = false
    @Published var formulaSortField: FormulaSortField = .size
    @Published var formulaSortAscending = false

    @Published var operationState: OperationState = .idle
    @Published var operationLog: [String] = []
    /// False once stopping has begun or only the result check is left.
    @Published private(set) var canStopOperation = false
    @Published var showOperationSheet = false

    /// The leave on the task screen, from its Review until Done.
    @Published var leaving: BrewLeaveTask?
    /// Asked while a leave waits; nothing has changed yet.
    @Published var forceQuitQuestion: ForceQuitQuestion?
    @Published var pendingConfirmation: PendingConfirmation?
    /// The batch on the task screen, from Confirm until Done; nil for work that still has a sheet.
    @Published var taskRun: BrewTaskRun?
    @Published private(set) var tabSelections = TabState()
    /// One line per fact about the finished operation.
    @Published var operationSummary: [String] = []
    /// Commands to run in Terminal, because Homebrew asked for a password Pare can't give it.
    @Published private(set) var passwordCommands: [String] = []
    /// Casks the upgrade left without a working app.
    @Published private(set) var repairs: [CaskRepair] = []
    @Published var reloadError: String?
    /// When Homebrew last fetched its list of newest versions.
    @Published private(set) var listDate: Date?
    @Published private(set) var isUpdatingList = false
    /// Newest line `brew update` printed.
    @Published private(set) var updateProgress: String?
    /// Shows the `brew cleanup` preview sheet (old versions and downloads).
    @Published var showCleanupSheet = false
    /// True while `brew cleanup` deletes; its model lives in the sheet.
    @Published private(set) var isCleaningUp = false
    /// Asked before Homebrew changes anything; nil means go.
    var busyCheck: BusyCheck = { nil }
    /// Work without a task screen that a run on the task screen also waits for.
    var outsideWorkCheck: BusyCheck = { nil }
    /// Says why a request did nothing while a Review waits.
    var onRefusedRequest: (String) -> Void = { _ in }

    // MARK: - Computed

    var isInstalled: Bool { runner.isInstalled }

    var isOperationRunning: Bool {
        if case .running = operationState { return true }
        return false
    }

    /// A run, or its unread Result, holds the task screen.
    var hasTaskRun: Bool { taskRun != nil || leaving?.isStarted == true }

    // MARK: - Private

    /// Homebrew can need a few seconds to end after Ctrl-C.
    private static let stopTimeoutSeconds: TimeInterval = 15

    let runner: BrewRunner
    private let activity: HomebrewActivity
    private let runningApps: any RunningAppsProviding
    let makeLeaver: @Sendable () -> CaskLeaveHomebrew
    /// Apps in the staging folder of Leave Homebrew; read before and after a leave.
    let strandedApps: @Sendable () -> [URL]
    private var operationTask: Task<Void, Never>?
    var adoptCheck: Task<Void, Never>?
    private let migrationAdvisor = MigrationAdvisor()
    private let appInventory = AppInventory()
    /// Streamed brew output pending publication (batched to avoid one
    /// `@Published` array mutation — and view diff — per output line).
    private var pendingLogLines: [String] = []
    private var logFlushScheduled = false

    let updater: BrewCatalogUpdater
    private var updateTask: Task<Void, Never>?

    /// Tells the Apps tab that its list is out of date.
    var onInstalledAppsChanged: (() -> Void)?
    private(set) var needsReload = false

    /// The list may be wrong after an uninstall in Apps; it is read again when the tab opens.
    func markStale() { needsReload = loadState != .idle }

    func loadIfNeeded() {
        // A reload clears the ticks the waiting Review came from.
        guard loadState == .idle || needsReload, !isOperationRunning, !isUpdatingList, shownTask == nil else { return }
        load()
    }

    init(
        runner: BrewRunner = .shared, activity: HomebrewActivity = .shared, updater: BrewCatalogUpdater? = nil,
        runningApps: any RunningAppsProviding = WorkspaceRunningAppsProvider(),
        makeLeaver: @escaping @Sendable () -> CaskLeaveHomebrew = { HomebrewManagerViewModel.leaver() },
        strandedApps: @escaping @Sendable () -> [URL] = { CaskLeaveHomebrew.strandedApps() }
    ) {
        self.runner = runner
        self.activity = activity
        self.runningApps = runningApps
        self.makeLeaver = makeLeaver
        self.strandedApps = strandedApps
        self.updater = updater ?? BrewCatalogUpdater(runner: runner)
    }

    // MARK: - Actions

    /// Fetches Homebrew's newest list, then reads everything again; never runs just because the screen opened.
    func refresh() {
        guard !isUpdatingList, !isOperationRunning, loadState != .loading, !hasTaskRun else { return }
        isUpdatingList = true
        updateProgress = nil
        updateTask = Task {
            let problem = await updateList()
            isUpdatingList = false
            load(notice: problem)
        }
    }

    func stopRefresh() { updateTask?.cancel() }

    /// Nil when the list is current, else one sentence on why it is not.
    private func updateList() async -> String? {
        do {
            try await updater.update { [weak self] line in
                Task { @MainActor in self?.updateProgress = line.replacingOccurrences(of: "==> ", with: "") }
            }
            return nil
        } catch {
            guard await activity.waitForCommands(seconds: Self.stopTimeoutSeconds) else {
                return "Homebrew is still updating. This list may be old."
            }
            return "\(Self.reason(for: error)) \(Self.oldListText(date: updater.lastUpdated()))"
        }
    }

    private static func reason(for error: Error) -> String {
        if error is CancellationError { return "Update stopped." }
        if case .timedOut = error as? BrewCleanupError { return "The update took too long." }
        return "Could not update Homebrew."
    }

    func load(notice: String? = nil) {
        guard loadState != .loading else { return }
        loadState = .loading
        needsReload = false
        listDate = updater.lastUpdated()
        Task {
            do {
                apply(try await BrewState.read(runner: runner, showAllFormulae: showAllFormulae))
                reloadError = notice
                loadState = .loaded
                loadMigrationCandidates()
            } catch {
                loadState = .error(error.localizedDescription)
            }
        }
    }

    func apply(_ state: BrewState) {
        formulae = state.formulae
        casks = state.casks
        outdated = state.outdated
        tabSelections.clearAll()
        reloadError = nil
    }

    /// Runs after the main list, because it needs the app scan.
    private func loadMigrationCandidates() {
        isLoadingMigrationCandidates = true
        Task {
            defer { isLoadingMigrationCandidates = false }
            let apps = await appInventory.scan()
            migrationCandidates = await migrationAdvisor.candidates(for: apps)
            tabSelections.clear(.migrate)
        }
    }

    func reloadFormulae() {
        guard loadState == .loaded, !hasTaskRun else { return }
        Task {
            do {
                (formulae, casks) = try await BrewInventory(runner: runner).scan(showAll: showAllFormulae)
                tabSelections.clear(.formulae)
                tabSelections.clear(.casks)
                reloadError = nil
            } catch {
                reloadError = "Could not refresh packages: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Selection

    func toggleSelection(id: String) {
        // The Result reads the list again, which would drop a tick made meanwhile.
        guard !hasTaskRun else { return }
        // Pinned outdated packages cannot be upgraded — keep selection aligned
        // with the action.
        if selectedTab == .outdated,
           let pkg = outdated.first(where: { $0.id == id }), pkg.pinned {
            return
        }
        tabSelections.toggle(id, in: selectedTab)
    }

    func isSelected(_ id: String) -> Bool {
        tabSelections.isSelected(id, in: selectedTab)
    }

    func selectAllVisible() {
        guard !hasTaskRun else { return }
        tabSelections.union(visibleSelectableIDs(in: selectedTab), in: selectedTab)
    }

    func clearSelection() {
        tabSelections.clear(selectedTab)
    }

    /// IDs eligible for multi-select in a tab's currently filtered list.
    private func visibleSelectableIDs(in tab: Tab) -> [String] {
        switch tab {
        case .formulae: return filteredFormulae.map(\.id)
        case .casks: return filteredCasks.map(\.id)
        case .outdated: return BrewBulkPlanning.selectableOutdatedIDs(from: filteredOutdated)
        case .migrate: return filteredMigrationCandidates.map(\.id)
        }
    }

    func cancelConfirmation() {
        adoptCheck?.cancel()
        pendingConfirmation = nil
    }

    func confirmPendingOperation() {
        guard let pending = pendingConfirmation, pending.canConfirm, busyCheck() == nil else { return }
        if pending.action.opensReview { return startTaskRun(pending) }
        pendingConfirmation = nil
        Task { @MainActor in
            self.runBatch(pending)
        }
    }

    func dismissOperation() {
        guard !isOperationRunning else { return }
        let finished = finishedReload
        if finished != nil { onInstalledAppsChanged?() }
        finishedReload = nil
        operationState = .idle
        taskRun = nil
        if leaving?.isStarted == true { leaving = nil }
        operationLog = []
        operationSummary = []
        passwordCommands = []
        repairs = []
        pendingLogLines = []
        showOperationSheet = false

        guard loadState == .loaded || loadState == .idle else { return }
        switch finished {
        case .everything: load()
        // Adopted casks must leave the Adopt list, uninstalled ones may join it.
        case .candidatesOnly: loadMigrationCandidates()
        case nil: break
        }
    }

    // MARK: - Private

    /// What still has to be read again once the operation sheet closes.
    enum FinishedReload { case everything, candidatesOnly }

    var finishedReload: FinishedReload?
    private var stepsNeedingPassword: [BrewStep] = []
    private var appsToQuit: [String] = []

    func requestConfirmation(
        action: ConfirmationAction, steps: [BrewStep], casks: [BrewCask] = [], appPaths: [String: String] = [:]
    ) {
        guard !steps.isEmpty, !refusesWhileTaskShows(), !isOperationRunning, !isUpdatingList else { return }
        pendingConfirmation = PendingConfirmation(action: action, steps: steps, casks: casks, appPaths: appPaths)
    }

    /// Asks brew to stop; the operation then waits for it, reports and reloads as usual.
    func stopOperation() {
        guard canStopOperation else { return }
        canStopOperation = false
        operationState = .running(label: BrewRunText.stopping)
        operationTask?.cancel()
    }

    func runBatch(_ pending: PendingConfirmation) {
        let (outdatedBefore, casksBefore) = (outdated, casks)
        let upgraded = casks.filter { cask in pending.targets.contains { !$0.isFormula && $0.token == cask.token } }
        let appsBefore = CaskAppsOnDisk(casks: upgraded, extraPaths: pending.appPaths)
        startOperation(label: "\(pending.action.title)…") { [self] in
            var exitedCleanly: Set<BrewTarget> = []
            stepsNeedingPassword = []
            appsToQuit = []
            for step in pending.steps where !Task.isCancelled {
                taskRun = taskRun?.starting(step.targets)
                if await run(step, of: pending) { exitedCleanly.formUnion(step.targets) }
                taskRun = taskRun?.ending(step.targets)
            }
            let wasStopped = Task.isCancelled
            guard await activity.waitForCommands(seconds: Self.stopTimeoutSeconds) else { return finishStillRunning() }
            endActivity()
            operationState = .running(label: BrewRunText.checking)
            let after = await readState()
            finish(BrewBatchReport(
                kind: pending.action.batchKind, targets: pending.targets, exitedCleanly: exitedCleanly,
                outdatedBefore: outdatedBefore, casksBefore: casksBefore,
                appChanges: appsBefore.changes(casks: after?.casks ?? casksBefore), after: after, wasStopped: wasStopped
            ), after: after)
        }
    }

    /// In its own task, because a stopped operation is cancelled and would stop this read too.
    private func readState() async -> BrewState? {
        let (runner, showAll) = (runner, showAllFormulae)
        return await Task { try? await BrewState.read(runner: runner, showAllFormulae: showAll) }.value
    }

    private func finishStillRunning() {
        flushLogNow()
        finishedReload = .everything
        operationSummary = ["Homebrew has not stopped yet.", "It may still be working."]
        operationState = .stopped
    }

    /// Streams one command into the log; true when brew exited cleanly.
    private func run(_ step: BrewStep, of pending: PendingConfirmation) async -> Bool {
        if let returned = step.targets.first(where: pending.hasReturned) {
            appendLog("Kept \(returned.name): its app is installed again.")
            keep(step, BrewRunText.installedAgain)
            return false
        }
        if let app = appToQuit(for: step, of: pending) {
            appendLog("Skipped \(step.targets.map(\.name).joined(separator: ", ")): \(app.name) is open.")
            appsToQuit = appsToQuit.filter { $0 != app.name } + [app.name]
            keep(step, BrewRunText.isOpen(app.name))
            return false
        }
        if let changed = await changedCandidate(in: step, of: pending) {
            appendLog("Skipped \(changed.appName): it changed after you confirmed.")
            keep(step, BrewRunText.changed)
            return false
        }
        guard !Task.isCancelled else { return false }
        appendLog("==> brew \(step.command.joined(separator: " "))")
        do {
            for try await line in runner.stream(step.command) {
                appendLog(line)
                if BrewPasswordFailure.isShown(in: line), stepsNeedingPassword.last != step { stepsNeedingPassword.append(step) }
            }
            // A stopped stream just ends; that is not a finished command.
            return !Task.isCancelled
        } catch {
            appendLog("Failed: \(error.localizedDescription)")
            return false
        }
    }

    private func appToQuit(for step: BrewStep, of pending: PendingConfirmation) -> RunningApp? {
        guard pending.action == .uninstallCasks else { return nil }
        let open = runningApps.runningApps()
        return step.targets.lazy.compactMap { pending.appToQuit(for: $0, among: open) }.first
    }

    /// Asked again right before the command: the app or the cask may no longer be what the sheet showed.
    private func changedCandidate(in step: BrewStep, of pending: PendingConfirmation) async -> MigrationCandidate? {
        for candidate in pending.candidates where step.targets.contains(where: { $0.token == candidate.caskToken }) {
            let verdict = await AdoptChecker(runner: runner).verdict(for: candidate)
            if !Task.isCancelled, verdict != pending.verdicts?[candidate.caskToken] { return candidate }
        }
        return nil
    }

    private func finish(_ report: BrewBatchReport, after: BrewState?) {
        flushLogNow()
        taskRun = taskRun?.reporting(report)
        if let after { apply(after) }
        finishedReload = after == nil ? .everything : .candidatesOnly
        operationSummary = report.lines + (appsToQuit.isEmpty ? [] : ["Quit \(appsToQuit.joined(separator: ", ")) first."])
        repairs = report.repairs
        // Upgrading a cask again fails while its app is missing.
        let broken = Set(report.repairs.map(\.token) + report.goneBefore.map(\.token))
        let retryable = report.notDone.filter { $0.isFormula || !broken.contains($0.token) }
        passwordCommands = stepsNeedingPassword
            .compactMap { $0.limited(to: Set(retryable))?.command }
            .map { "brew " + $0.joined(separator: " ") }
        switch report.outcome {
        case .succeeded: operationState = .succeeded
        case .partiallySucceeded: operationState = .partiallySucceeded
        case .stopped: operationState = .stopped
        case .failed: operationState = .failed(report.lines[0])
        }
    }

    private var activityID: UUID?

    /// Runs `work` behind the operation sheet or the task screen, where Stop cancels it and quitting asks first.
    func startOperation(label: String, holdsApp: Bool = false, _ work: @escaping @MainActor () async -> Void) {
        operationLog = []
        operationSummary = []
        passwordCommands = []
        repairs = []
        pendingLogLines = []
        finishedReload = nil
        // A task can start between the confirmation and this call; then nothing runs and the report says why.
        if let running = busyCheck() {
            // A run on the task screen goes back to its Review, which says what it waits for.
            if taskRun != nil { return taskRun = nil }
            if leaving != nil { return }
            operationState = .failed(TaskBusyText.waiting(for: running))
            showOperationSheet = true
            return
        }
        operationState = .running(label: label)
        canStopOperation = true
        showOperationSheet = taskRun == nil && leaving == nil
        let task = Task {
            await work()
            endActivity()
            operationTask = nil
        }
        operationTask = task
        activityID = activity.beginOperation(holdsApp: holdsApp) { task.cancel() }
    }

    /// From here on nothing is left that quitting could cut short.
    private func endActivity() {
        canStopOperation = false
        activityID.map(activity.end)
        activityID = nil
    }

    /// The model of the `brew cleanup` sheet, with this view model's gate; its run shows in `isCleaningUp`.
    func makeCleanupModel(action: BrewCleanupAction = BrewCleanupAction()) -> HomebrewCleanupModel {
        // Homebrew's own check excuses its task, which `brew cleanup` must wait for too.
        let model = HomebrewCleanupModel(action: action, busyCheck: { [weak self] in
            guard let self else { return OutsideWork.unknown }
            return self.busyCheck() ?? (self.shownTask?.phase == .progress ? self.shownTask?.label : nil)
        })
        model.$phase.map { $0 == .running }.removeDuplicates().assign(to: &$isCleaningUp)
        return model
    }

    // MARK: - Batched operation log

    /// Buffer a streamed output line; the published log is updated at most
    /// ~12×/second instead of once per line.
    func appendLog(_ line: String) {
        pendingLogLines.append(line)
        scheduleLogFlush()
    }

    private func scheduleLogFlush() {
        guard !logFlushScheduled else { return }
        logFlushScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)
            self?.logFlushScheduled = false
            self?.flushLogNow()
        }
    }

    func flushLogNow() {
        guard !pendingLogLines.isEmpty else { return }
        operationLog.append(contentsOf: pendingLogLines)
        pendingLogLines.removeAll()
    }
}

#if DEBUG
extension HomebrewManagerViewModel {
    /// Snapshot scenes only: a loaded screen without reading Homebrew.
    func applySnapshot(state: BrewState, candidates: [MigrationCandidate], listDate: Date) {
        apply(state)
        migrationCandidates = candidates
        self.listDate = listDate
        loadState = .loaded
    }

    func applySnapshotUpdating(line: String) {
        isUpdatingList = true
        updateProgress = line
    }

    func applySnapshotOperation(
        _ state: OperationState, log: [String], summary: [String] = [], passwordCommands: [String] = [], repairs: [CaskRepair] = [],
        run: BrewTaskRun? = nil
    ) {
        taskRun = run
        operationState = state
        operationLog = log
        operationSummary = summary
        self.passwordCommands = passwordCommands
        self.repairs = repairs
        canStopOperation = isOperationRunning
    }

    func applySnapshotLeave(_ leaving: BrewLeaveTask, state: OperationState, log: [String], summary: [String] = []) {
        self.leaving = leaving
        applySnapshotOperation(state, log: log, summary: summary)
    }
}
#endif
