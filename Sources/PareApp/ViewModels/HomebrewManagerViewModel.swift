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
        /// Some items succeeded and some failed in a multi-item batch.
        case partiallySucceeded
        case stopped
        case failed(String)
    }

    enum ConfirmationAction: String, Identifiable {
        case uninstallFormulae, uninstallCasks, upgradePackages, adoptApps

        var id: String { rawValue }
        var title: String {
            switch self {
            case .uninstallFormulae: return "Uninstall Formulae"
            case .uninstallCasks: return "Uninstall Casks"
            case .upgradePackages: return "Upgrade Packages"
            case .adoptApps: return "Adopt Apps"
            }
        }
        var batchKind: BrewBatchKind {
            switch self {
            case .uninstallFormulae, .uninstallCasks: return .uninstall
            case .upgradePackages: return .upgrade
            case .adoptApps: return .adopt
            }
        }
    }

    struct PendingConfirmation: Identifiable {
        let id = UUID()
        let action: ConfirmationAction
        private(set) var steps: [BrewStep]
        /// Adopt only: the apps, and what Homebrew says about each by cask; nil until it has answered.
        private(set) var candidates: [MigrationCandidate] = []
        private(set) var verdicts: [String: AdoptVerdict]?
        /// The casks as the user saw them; a reload while the sheet is open must not change what was agreed to.
        var casks: [BrewCask] = []
        /// By cask token, an app the user asked to update; Homebrew names no path for some casks.
        private(set) var appPaths: [String: String] = [:]

        /// Checked right before each command, because the app may be back since the list was read.
        func hasReturned(_ target: BrewTarget) -> Bool {
            casks.contains { $0.token == target.token && $0.hasReturned }
        }

        /// Another copy of an app that is gone, or another product, that `brew uninstall` would close.
        func appToQuit(for target: BrewTarget, among apps: [RunningApp]) -> RunningApp? {
            casks.first { $0.token == target.token && $0.isOrphaned }?.appToQuit(among: apps)
        }

        init(action: ConfirmationAction, steps: [BrewStep], casks: [BrewCask] = [], appPaths: [String: String] = [:]) {
            (self.action, self.steps) = (action, steps)
            (self.casks, self.appPaths) = (casks, appPaths)
        }

        init(adopting candidates: [MigrationCandidate]) {
            self.init(action: .adoptApps, steps: candidates.map(BrewBulkPlanning.adoptStep(for:)))
            self.candidates = candidates
        }

        private var isUninstall: Bool { action.batchKind == .uninstall }
        private var removesRecordsOnly: Bool { !casks.isEmpty && casks.allSatisfy(\.removesOnlyRecord) }

        /// What the title does not say, one line per fact.
        var facts: [String] {
            switch action {
            case .uninstallFormulae: return []
            // Homebrew adds outdated formulae that need these or that these need.
            case .upgradePackages: return targets.contains(where: \.isFormula) ? ["Homebrew may also upgrade related packages."] : []
            case .uninstallCasks: return [uninstallCasksFact]
            case .adoptApps: return ["Homebrew will manage these apps."]
            }
        }

        private var uninstallCasksFact: String {
            let removesLoginItems = casks.contains(where: \.removesLoginItems)
            if removesRecordsOnly {
                return (removesLoginItems ? "Removes Homebrew's record and the app's login item." : "Removes only Homebrew's record.")
                    + " The app is gone already."
            }
            let removesItems = removesLoginItems || casks.contains(where: \.removesLaunchItems)
            guard !casks.isEmpty, casks.allSatisfy({ $0.isOrphaned && !$0.hasReturned }) else {
                return removesItems ? "Also removes their apps and background items." : "Also removes their apps."
            }
            return "The app is gone already." + (removesItems ? " Also removes its background items." : "")
        }

        private static let quitWarning = "Homebrew may quit open apps. Save your work first."

        var warnings: [String] {
            if isUninstall {
                guard !removesRecordsOnly else { return [] }
                let quitsApps = casks.contains { !$0.closedAppIDs.isEmpty }
                return ["Skips the Trash. Can't be undone."] + (quitsApps ? [Self.quitWarning] : [])
            }
            // Homebrew quits a cask's running app before it upgrades it.
            let upgradesCask = action == .upgradePackages && targets.contains { !$0.isFormula }
            return upgradesCask ? [Self.quitWarning] : []
        }

        var isChecking: Bool { !candidates.isEmpty && verdicts == nil }
        var canConfirm: Bool { !isChecking && !steps.isEmpty }

        /// Leaves only the apps Homebrew can take over.
        mutating func resolve(_ verdicts: [String: AdoptVerdict]) {
            self.verdicts = verdicts
            steps = candidates.filter { verdicts[$0.caskToken]?.canAdopt == true }.map(BrewBulkPlanning.adoptStep(for:))
        }

        var targets: [BrewTarget] { steps.flatMap(\.targets) }
        var names: [String] { targets.map(\.name) }
        var commands: [[String]] { steps.map(\.command) }
    }

    /// One selection container for all four tabs — replaces the previous four
    /// parallel `Set<String>` properties and their per-method `switch` dispatchers.
    struct TabState {
        private var selections: [Tab: Set<String>] = [:]

        subscript(tab: Tab) -> Set<String> {
            get { selections[tab] ?? [] }
            set { selections[tab] = newValue }
        }

        func isSelected(_ id: String, in tab: Tab) -> Bool {
            self[tab].contains(id)
        }

        func count(in tab: Tab) -> Int {
            self[tab].count
        }

        mutating func toggle(_ id: String, in tab: Tab) {
            if self[tab].contains(id) {
                self[tab].remove(id)
            } else {
                self[tab].insert(id)
            }
        }

        mutating func union<S: Sequence>(_ ids: S, in tab: Tab) where S.Element == String {
            self[tab].formUnion(ids)
        }

        mutating func clear(_ tab: Tab) {
            selections[tab] = []
        }

        mutating func clearAll() {
            selections = [:]
        }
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

    /// Cask pending confirmation for Leave Homebrew.
    @Published var leaveConfirmCask: BrewCask?
    @Published var leaveForceQuit = false
    @Published var pendingConfirmation: PendingConfirmation?
    @Published private(set) var tabSelections = TabState()
    /// One line per fact about the finished operation.
    @Published var operationSummary: [String] = []
    /// Commands to run in Terminal, because Homebrew asked for a password Pare can't give it.
    @Published private(set) var passwordCommands: [String] = []
    /// Casks the upgrade left without a working app.
    @Published private(set) var repairs: [CaskRepair] = []
    /// Non-nil when a background formulae refresh failed (R0.9 — no silent failures).
    @Published var reloadError: String?
    /// When Homebrew last fetched its list of newest versions.
    @Published private(set) var listDate: Date?
    @Published private(set) var isUpdatingList = false
    /// Newest line `brew update` printed.
    @Published private(set) var updateProgress: String?
    /// Shows the `brew cleanup` preview sheet (old versions and downloads).
    @Published var showCleanupSheet = false

    // MARK: - Computed

    var isInstalled: Bool { runner.isInstalled }

    /// Exactly what Upgrade All counts and upgrades.
    var upgradeAllPackages: [BrewOutdatedPackage] {
        BrewBulkPlanning.upgradeablePackages(from: BrewListFiltering.brewManagedOutdated(outdated))
    }

    /// Exactly what the self-updating section's button counts and upgrades.
    var selfUpdatingPackages: [BrewOutdatedPackage] {
        BrewBulkPlanning.upgradeablePackages(from: BrewListFiltering.autoUpdateOutdated(outdated))
    }

    var filteredFormulae: [BrewFormula] {
        BrewListFiltering.filterFormulae(
            formulae,
            search: searchText,
            sortField: formulaSortField,
            ascending: formulaSortAscending
        )
    }

    func toggleFormulaSort(_ field: FormulaSortField) {
        if formulaSortField == field {
            formulaSortAscending.toggle()
        } else {
            formulaSortField = field
            formulaSortAscending = field == .name
        }
    }

    var filteredCasks: [BrewCask] {
        BrewListFiltering.filterCasks(casks, search: searchText)
    }

    var orphanedCasksCount: Int { casks.filter(\.isOrphaned).count }

    var filteredOutdated: [BrewOutdatedPackage] {
        BrewListFiltering.filterOutdated(outdated, search: searchText)
    }

    var filteredMigrationCandidates: [MigrationCandidate] {
        BrewListFiltering.filterMigrationCandidates(migrationCandidates, search: searchText)
    }

    var selectedCount: Int {
        tabSelections.count(in: selectedTab)
    }

    /// Count of selected items that can actually run the current tab's bulk action.
    /// On Outdated, pinned packages are excluded (they cannot be upgraded).
    var actionableSelectedCount: Int {
        guard selectedTab == .outdated else { return selectedCount }
        let selected = tabSelections[.outdated]
        return outdated.filter { selected.contains($0.id) && !$0.pinned }.count
    }

    var isOperationRunning: Bool {
        if case .running = operationState { return true }
        return false
    }

    // MARK: - Private

    /// Homebrew can need a few seconds to end after Ctrl-C.
    private static let stopTimeoutSeconds: TimeInterval = 15

    let runner: BrewRunner
    private let activity: HomebrewActivity
    private let runningApps: any RunningAppsProviding
    private var operationTask: Task<Void, Never>?
    private var adoptCheck: Task<Void, Never>?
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
    private var needsReload = false

    /// The list may be wrong after an uninstall in Apps; it is read again when the tab opens.
    func markStale() { needsReload = loadState != .idle }

    func loadIfNeeded() {
        guard loadState == .idle || needsReload, !isOperationRunning, !isUpdatingList else { return }
        load()
    }

    init(
        runner: BrewRunner = .shared, activity: HomebrewActivity = .shared, updater: BrewCatalogUpdater? = nil,
        runningApps: any RunningAppsProviding = WorkspaceRunningAppsProvider()
    ) {
        self.runner = runner
        self.activity = activity
        self.runningApps = runningApps
        self.updater = updater ?? BrewCatalogUpdater(runner: runner)
    }

    // MARK: - Actions

    /// Fetches Homebrew's newest list, then reads everything again; never runs just because the screen opened.
    func refresh() {
        guard !isUpdatingList, !isOperationRunning, loadState != .loading else { return }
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

    static func oldListText(date: Date?) -> String {
        guard let date else { return "Showing the old list." }
        return "Showing the list from \(date.formatted(date: .abbreviated, time: .shortened))."
    }

    var listDateText: String? {
        listDate.map { "List updated \($0.formatted(date: .abbreviated, time: .shortened))" }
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
        guard loadState == .loaded else { return }
        Task {
            do {
                (formulae, casks) = try await BrewInventory(runner: runner).scan(showAll: showAllFormulae)
                tabSelections.clear(.formulae)
                tabSelections.clear(.casks)
                reloadError = nil
            } catch {
                // R0.9: never fail silently — keep the existing list but say why
                // the refresh didn't happen.
                reloadError = "Could not refresh packages: \(error.localizedDescription)"
            }
        }
    }

    func requestUpgradeAll() {
        requestConfirmation(action: .upgradePackages, steps: BrewBulkPlanning.upgradeSteps(for: upgradeAllPackages))
    }

    func requestUpgradeSelfUpdating() {
        requestConfirmation(action: .upgradePackages, steps: BrewBulkPlanning.upgradeSteps(for: selfUpdatingPackages))
    }

    func upgrade(package: BrewOutdatedPackage) {
        guard !package.pinned else { return }
        requestConfirmation(action: .upgradePackages, steps: [BrewBulkPlanning.upgradeStep(for: package)])
    }

    func uninstall(formula: BrewFormula) {
        requestConfirmation(action: .uninstallFormulae, steps: [BrewBulkPlanning.uninstallStep(for: formula)])
    }

    func uninstall(cask: BrewCask) {
        requestConfirmation(action: .uninstallCasks, steps: [BrewBulkPlanning.uninstallStep(for: cask)], casks: [cask])
    }

    /// Begin Leave Homebrew flow — shows confirmation sheet.
    func requestLeaveHomebrew(cask: BrewCask) {
        guard !isOperationRunning, !isUpdatingList else { return }
        leaveForceQuit = false
        leaveConfirmCask = cask
    }

    func cancelLeaveHomebrew() {
        leaveConfirmCask = nil
        leaveForceQuit = false
    }

    /// Detach cask from Homebrew while keeping the app on disk (no zap).
    func confirmLeaveHomebrew() {
        guard let cask = leaveConfirmCask else { return }
        let forceQuit = leaveForceQuit
        leaveConfirmCask = nil
        leaveForceQuit = false

        startOperation(label: "Leaving Homebrew: \(cask.token)…", holdsApp: true) { [self] in
            await leave(cask, forceQuit: forceQuit)
        }
    }

    private func leave(_ cask: BrewCask, forceQuit: Bool) async {
        do {
            let result = try await CaskLeaveHomebrew().leave(cask: cask, forceQuitRunning: forceQuit) { [self] line in
                Task { @MainActor in self.appendLog(line) }
            }
            casks.removeAll { $0.token == result.token }
            operationSummary = ["\(result.token) left Homebrew. The app stays."]
            operationState = .succeeded
        } catch {
            appendLog(error.localizedDescription)
            // A failed restore is the one case where the app is not back in its place.
            if Task.isCancelled, !Self.isRestoreFailure(error) {
                operationSummary = ["Stopped. The app stays installed."]
                operationState = .stopped
            } else {
                operationState = .failed(error.localizedDescription)
            }
        }
        flushLogNow()
        finishedReload = .everything
    }

    private static func isRestoreFailure(_ error: Error) -> Bool {
        if case .restoreFailed = error as? CaskLeaveError { return true }
        return false
    }

    func migrate(candidate: MigrationCandidate) {
        requestAdopt([candidate])
    }

    /// Opens the sheet at once; its button waits until Homebrew has said what it would do with each app.
    private func requestAdopt(_ candidates: [MigrationCandidate]) {
        guard !isOperationRunning, !isUpdatingList, !candidates.isEmpty else { return }
        let pending = PendingConfirmation(adopting: candidates)
        pendingConfirmation = pending
        adoptCheck?.cancel()
        adoptCheck = Task {
            let verdicts = await AdoptChecker(runner: runner).verdicts(for: candidates)
            guard !Task.isCancelled, pendingConfirmation?.id == pending.id else { return }
            pendingConfirmation?.resolve(verdicts)
        }
    }

    // MARK: - Selection

    func toggleSelection(id: String) {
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

    func requestBulkAction() {
        let selected = tabSelections[selectedTab]
        switch selectedTab {
        case .formulae:
            let values = formulae.filter { selected.contains($0.id) }
            requestConfirmation(action: .uninstallFormulae, steps: values.map(BrewBulkPlanning.uninstallStep(for:)))
        case .casks:
            let values = casks.filter { selected.contains($0.id) }
            requestConfirmation(action: .uninstallCasks, steps: values.map(BrewBulkPlanning.uninstallStep(for:)), casks: values)
        case .outdated:
            let values = BrewBulkPlanning.upgradeablePackages(from: outdated.filter { selected.contains($0.id) })
            requestConfirmation(action: .upgradePackages, steps: values.map(BrewBulkPlanning.upgradeStep(for:)))
        case .migrate:
            let values = migrationCandidates.filter { selected.contains($0.id) }
            requestAdopt(values)
        }
    }

    func cancelConfirmation() {
        adoptCheck?.cancel()
        pendingConfirmation = nil
    }

    func confirmPendingOperation() {
        guard let pending = pendingConfirmation, pending.canConfirm else { return }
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
    private enum FinishedReload { case everything, candidatesOnly }

    private var finishedReload: FinishedReload?
    private var stepsNeedingPassword: [BrewStep] = []
    private var appsToQuit: [String] = []

    func requestConfirmation(
        action: ConfirmationAction, steps: [BrewStep], casks: [BrewCask] = [], appPaths: [String: String] = [:]
    ) {
        guard !isOperationRunning, !isUpdatingList, !steps.isEmpty else { return }
        pendingConfirmation = PendingConfirmation(action: action, steps: steps, casks: casks, appPaths: appPaths)
    }

    /// Asks brew to stop; the operation then waits for it, reports and reloads as usual.
    func stopOperation() {
        guard canStopOperation else { return }
        canStopOperation = false
        operationState = .running(label: "Stopping…")
        operationTask?.cancel()
    }

    private func runBatch(_ pending: PendingConfirmation) {
        let (outdatedBefore, casksBefore) = (outdated, casks)
        let upgraded = casks.filter { cask in pending.targets.contains { !$0.isFormula && $0.token == cask.token } }
        let appsBefore = CaskAppsOnDisk(casks: upgraded, extraPaths: pending.appPaths)
        startOperation(label: "\(pending.action.title)…") { [self] in
            var exitedCleanly: Set<BrewTarget> = []
            stepsNeedingPassword = []
            appsToQuit = []
            for step in pending.steps where !Task.isCancelled {
                if await run(step, of: pending) { exitedCleanly.formUnion(step.targets) }
            }
            let wasStopped = Task.isCancelled
            guard await activity.waitForCommands(seconds: Self.stopTimeoutSeconds) else { return finishStillRunning() }
            endActivity()
            operationState = .running(label: "Checking the result…")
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
            return false
        }
        if let app = appToQuit(for: step, of: pending) {
            appendLog("Skipped \(step.targets.map(\.name).joined(separator: ", ")): \(app.name) is open.")
            appsToQuit = appsToQuit.filter { $0 != app.name } + [app.name]
            return false
        }
        if let changed = await changedCandidate(in: step, of: pending) {
            appendLog("Skipped \(changed.appName): it changed after you confirmed.")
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

    /// Runs `work` behind the operation sheet, where Stop cancels it and quitting asks first.
    private func startOperation(label: String, holdsApp: Bool = false, _ work: @escaping @MainActor () async -> Void) {
        operationLog = []
        operationSummary = []
        passwordCommands = []
        repairs = []
        pendingLogLines = []
        finishedReload = nil
        operationState = .running(label: label)
        canStopOperation = true
        showOperationSheet = true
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

    // MARK: - Batched operation log

    /// Buffer a streamed output line; the published log is updated at most
    /// ~12×/second instead of once per line.
    private func appendLog(_ line: String) {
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

    private func flushLogNow() {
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
        _ state: OperationState, log: [String], summary: [String] = [], passwordCommands: [String] = [], repairs: [CaskRepair] = []
    ) {
        operationState = state
        operationLog = log
        operationSummary = summary
        self.passwordCommands = passwordCommands
        self.repairs = repairs
        canStopOperation = isOperationRunning
    }
}
#endif
