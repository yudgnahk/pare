import Foundation
import SwiftUI
import PareCore

@MainActor
final class AppManagerViewModel: ObservableObject {

    enum SortField: String, CaseIterable {
        case name = "Name"
        case size = "Size"
        case installDate = "Installed"
        case lastUsed = "Last Used"
    }

    enum UninstallState: Equatable {
        case idle
        case confirming
        case uninstalling
        /// Putting a finished uninstall back; Progress like the run itself.
        case undoing
        case finished
    }

    // MARK: - Published state

    @Published var loadState: LoadState = .idle
    @Published var apps: [InstalledApp] = []
    @Published var searchText: String = ""
    @Published var showSystemApps = false
    @Published var showOnlyOutdated = false
    @Published var sortField: SortField = .size
    @Published var sortAscending = false
    @Published var checkingUpdates = false
    /// True after the user has run at least one successful update check this session.
    @Published var hasCheckedUpdates = false
    /// The apps Homebrew is being asked about for an update Review.
    @Published var updatingAppIDs: Set<String> = []
    @Published var isAskingForAllUpdates = false
    @Published var updateFeedback: String?

    @Published private(set) var selectedAppIDs: Set<String> = []
    @Published var uninstallState: UninstallState = .idle
    @Published var uninstallBatch: UninstallBatch?
    /// Filled one app at a time while the batch runs.
    @Published var uninstallOutcomes: [AppUninstallOutcome] = []
    @Published private(set) var lastUninstall: UninstallSummary?
    /// Refused apps whose own processes Pare may ask to quit.
    @Published var quittableAppIDs: Set<String> = []
    /// By app ID, for removed apps that Homebrew installed.
    @Published var homebrewRecords: [String: HomebrewRecordStep] = [:]
    /// Outlives the Result it was started from, which can be closed meanwhile.
    @Published var isRemovingRecord = false
    /// Opened rows and groups (`UninstallOpenKey`); kept here so a tab switch keeps them, dropped with the task.
    @Published var uninstallOpenKeys: Set<String> = []
    @Published var uninstallPathLists = UninstallPathLists()
    /// Undo records of this task, oldest first; Try Again and Quit and Continue add theirs.
    @Published var uninstallRecords: [UninstallRecord] = []
    /// Records the running Undo still has to do; the first is being put back.
    @Published var undoQueue: [UUID] = []
    @Published var isStoppingUninstall = false
    /// By app ID: the app's system files, read once per leftover check and again when Pare becomes active.
    @Published var systemGuides: [String: SystemFilesGuide] = [:]

    /// Tells the Homebrew tab that its list is out of date.
    var onInstalledAppsChanged: (() -> Void)?
    /// Plans who updates each app and opens the update screen.
    weak var homebrew: HomebrewManagerViewModel?
    /// The update task while it covers Apps; nil means Apps is free for an uninstall.
    var updateTaskOnPage: @MainActor () -> TaskStatus? = { nil }
    /// Says why a request did nothing while another task holds Apps.
    var onRefusedRequest: (String) -> Void = { _ in }
    /// App name and reason, when Homebrew's record stayed after its Result was closed.
    var onRecordNotRemoved: (String, String) -> Void = { _, _ in }
    var bundleVersion: (String) -> BundleVersion? = BundleVersion.read(appPath:)
    var needsReload = false
    /// What the user confirmed; Quit and Continue runs exactly this again.
    var uninstallRequests: [AppUninstallRequest] = []
    /// Asked before files move; the store answers for every other task and for work without a task screen.
    var busyCheck: BusyCheck = { nil }
    /// By app ID, read while the bundle was there: a trashed one only yields the generic icon.
    var uninstallIcons: [String: NSImage] = [:]
    /// How many apps the current run, or records the current Undo, was asked to do.
    var uninstallRunCount = 0
    /// Removed in this task, by app ID: an Undo lists them again before the next check reads `apps`.
    var removedApps: [String: InstalledApp] = [:]
    var stopFlag = UninstallStopFlag()
    /// By app ID: the system files check whose answer is still wanted.
    var systemChecks: [String: SystemFilesCheck] = [:]
    var openUninstallerApp: (URL) -> Void = { NSWorkspace.shared.openApplication(at: $0, configuration: NSWorkspace.OpenConfiguration()) }
    var revealInFinder: ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }
    /// History's restore; the store connects it.
    var restoreRecord: RecordRestorer = { _, _ in .unreadable }

    // MARK: - Private

    private let scanApps: AppScanner
    private let checker = OutdatedChecker()
    private var scanTask: Task<Void, Never>?
    private var updateCheckTask: Task<Void, Never>?
    private var leftoverTask: Task<Void, Never>?
    private let leftoverFinder: LeftoverFinder
    let batchRunner: UninstallBatchRunner
    let bundleState: BundleStateReader
    let processQuitter: any BundleProcessQuitting
    let caskRecords: any CaskRecordCleaning
    let homebrewIsBusy: () -> Bool
    let systemFiles: any SystemFilesInspecting

    typealias LeftoverFinder = @Sendable (_ app: InstalledApp, _ otherBundleIDs: Set<String>, _ otherCopyPaths: [String]) -> [AppLeftover]

    typealias AppScanner = @Sendable () async -> [InstalledApp]

    typealias BundleStateReader = (InstalledApp) -> AppBundleState

    init(
        leftoverFinder: LeftoverFinder? = nil,
        batchRunner: UninstallBatchRunner = UninstallBatchRunner(),
        bundleState: BundleStateReader? = nil,
        processQuitter: any BundleProcessQuitting = BundleProcessQuitter(quitter: ProcessQuitter(signaller: AppProcessSignaller())),
        caskRecords: any CaskRecordCleaning = CaskRecordCleaner(),
        homebrewIsBusy: @escaping () -> Bool = { HomebrewActivity.shared.isChanging },
        systemFiles: any SystemFilesInspecting = SystemFilesInspector(),
        scanApps: AppScanner? = nil
    ) {
        let uninstaller = AppUninstaller()
        self.batchRunner = batchRunner
        self.leftoverFinder = leftoverFinder ?? { app, otherBundleIDs, otherCopyPaths in
            uninstaller.findLeftovers(for: app, otherBundleIDs: otherBundleIDs, otherCopyPaths: otherCopyPaths)
        }
        self.bundleState = bundleState ?? { uninstaller.bundleState(of: $0) }
        self.processQuitter = processQuitter
        self.caskRecords = caskRecords
        self.homebrewIsBusy = homebrewIsBusy
        self.systemFiles = systemFiles
        let inventory = AppInventory()
        self.scanApps = scanApps ?? { await inventory.scan() }
    }

    // MARK: - Computed

    /// Apple's own apps can't be removed, so they stay out until asked for.
    var listedApps: [InstalledApp] { showSystemApps ? apps : apps.filter { !$0.isSystemApp } }

    var filteredApps: [InstalledApp] {
        var result = listedApps

        if showOnlyOutdated { result = result.filter { $0.updateInfo?.hasUpdate == true } }
        if !searchText.isEmpty {
            result = result.filter {
                $0.name.localizedCaseInsensitiveContains(searchText)
                    || ($0.bundleID?.localizedCaseInsensitiveContains(searchText) == true)
            }
        }

        result.sort { a, b in
            let ascending: Bool
            switch sortField {
            case .name:
                ascending = a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .size:
                ascending = a.sizeBytes < b.sizeBytes
            case .installDate:
                ascending = (a.installDate ?? .distantPast) < (b.installDate ?? .distantPast)
            case .lastUsed:
                ascending = (a.lastUsed ?? .distantPast) < (b.lastUsed ?? .distantPast)
            }
            return sortAscending ? ascending : !ascending
        }

        return result
    }

    var totalSizeBytes: Int64 { listedApps.reduce(0) { $0 + $1.sizeBytes } }
    var outdatedCount: Int { apps.filter { $0.updateInfo?.hasUpdate == true }.count }

    // MARK: - Actions

    func loadApps() {
        guard loadState != .loading else { return }
        // While files move, no scan can be right; it runs when the task closes.
        guard !isUninstallBusy else {
            needsReload = true
            return
        }
        loadState = .loading
        needsReload = false

        // Snapshot update results so a Refresh does not wipe the "Updates only" list.
        let previous = UpdateInfoMerger.Snapshot(apps: apps)
        let shouldRecheckUpdates = hasCheckedUpdates || showOnlyOutdated || !previous.byBundleID.isEmpty

        scanTask = Task {
            let found = await scanApps()
            guard !Task.isCancelled else { return }

            guard !found.isEmpty else {
                // /System/Applications always exists, so an empty inventory means the scan failed.
                self.loadState = .error(
                    "No apps found. Check permissions and try again."
                )
                return
            }

            self.apps = UpdateInfoMerger.merge(scanned: found, previous: previous)
            self.loadState = .loaded

            // Re-verify after inventory refresh so the filter stays accurate.
            if shouldRecheckUpdates {
                await self.performUpdateCheck()
            }
        }
    }

    func checkForUpdates() {
        guard !checkingUpdates, !apps.isEmpty else { return }
        updateCheckTask?.cancel()
        updateCheckTask = Task {
            await performUpdateCheck()
        }
    }

    /// Stops a scan that began before the list changed: its answer would bring the older state back.
    func dropOlderScan() {
        guard loadState == .loading else { return }
        scanTask?.cancel()
        loadState = .loaded
        needsReload = true
    }

    func cancelLoad() {
        scanTask?.cancel()
        loadState = .idle
    }

    func toggleSort(_ field: SortField) {
        if sortField == field {
            sortAscending.toggle()
        } else {
            sortField = field
            sortAscending = field == .name
        }
    }

    func dismissUpdateFeedback() {
        updateFeedback = nil
    }

    // MARK: - Uninstall flow

    /// Selected apps still listed, including any the current filter hides.
    var selectedApps: [InstalledApp] {
        apps.filter { !$0.isSystemApp && selectedAppIDs.contains($0.id) }
    }

    func setApp(_ app: InstalledApp, selected: Bool) {
        guard !app.isSystemApp else { return }
        selectedAppIDs = selected ? selectedAppIDs.union([app.id]) : selectedAppIDs.subtracting([app.id])
    }

    func clearAppSelection() {
        selectedAppIDs = []
    }

    func requestUninstall(for app: InstalledApp) {
        openUninstall([app])
    }

    func requestUninstallSelected() {
        openUninstall(selectedApps)
    }

    private func openUninstall(_ targets: [InstalledApp]) {
        guard !isUninstallBusy, !refuses(whileShown: updateTaskOnPage()) else { return }
        let batch = UninstallBatch(apps: targets) { AppUninstaller.linkRefusal(for: $0)?.localizedDescription }
            .updatingBundleStates(bundleState)
        guard !batch.items.isEmpty else { return }
        // The state first: the task status then never shows the old result with the new apps.
        uninstallState = .confirming
        uninstallBatch = batch
        resetUninstallResults()
        resetUninstallUndo()
        resetSystemFiles()
        uninstallIcons = [:]
        lastUninstall = nil
        resetOpenRows()
        openTheOnlyApp(of: batch)
        checkLeftovers(of: batch)
    }

    /// Sizing and the VM walk can take seconds on a large app, so they run off the main actor.
    func checkLeftovers(of batch: UninstallBatch) {
        leftoverTask?.cancel()
        let installed = apps
        let finder = leftoverFinder
        leftoverTask = Task {
            for item in batch.items where !item.isChecked {
                let scope = batch.scope(for: item.app, installedApps: installed)
                let found = await Task.detached(priority: .userInitiated) {
                    finder(item.app, scope.otherBundleIDs, scope.otherCopyPaths)
                }.value
                guard !Task.isCancelled, let current = uninstallBatch, current.id == batch.id else { return }
                uninstallBatch = current.receiving(found, forApp: item.id, batchID: batch.id)
                guard let checked = uninstallBatch?.items.first(where: { $0.id == item.id }) else { return }
                openShortPathGroups(of: checked)
                checkSystemFiles(of: checked)
            }
        }
    }

    // MARK: - Uninstall choices

    var canConfirmUninstall: Bool {
        uninstallState == .confirming && uninstallBatch?.canUninstall == true
    }

    func applyToAll(_ choice: UninstallChoice) {
        updateBatch { $0.applyingToAll(choice) }
    }

    func setChoice(_ choice: UninstallChoice, for item: AppUninstallItem) {
        updateBatch { $0.setting(choice, forApp: item.id) }
    }

    func setLeftover(_ leftover: AppLeftover, ticked: Bool, for item: AppUninstallItem) {
        updateBatch { $0.settingLeftover(leftover.path, ticked: ticked, forApp: item.id) }
    }

    func setGroup(_ kind: UninstallGroupKind, ticked: Bool, for item: AppUninstallItem) {
        guard !kind.needsPathTicks else { return }
        updateBatch { $0.settingGroup(kind, ticked: ticked, forApp: item.id) }
    }

    private func updateBatch(_ change: (UninstallBatch) -> UninstallBatch) {
        guard uninstallState == .confirming else { return }
        uninstallBatch = uninstallBatch.map(change)
    }

    // MARK: - Running the uninstall

    func confirmUninstall() {
        guard canConfirmUninstall, busyCheck() == nil, let batch = uninstallBatch else { return }
        let requests = batch.requests(installedApps: apps)
        let runner = batchRunner
        let stop = UninstallStopFlag()
        uninstallRequests = requests
        stopFlag = stop
        uninstallRunCount = requests.count
        dropOlderScan()
        uninstallState = .uninstalling
        Task {
            let outcomes = await runner.run(
                requests, onOutcome: { [weak self] outcome in await self?.record(outcome) },
                shouldContinue: { !stop.isSet }
            )
            finishUninstall(UninstallSummary(outcomes))
        }
    }

    func record(_ outcome: AppUninstallOutcome) {
        uninstallOutcomes = uninstallOutcomes + [outcome]
        keepUndoRecord(of: outcome)
        guard outcome.isAppRemoved else { return }
        removedApps = removedApps.merging([outcome.id: outcome.app]) { _, new in new }
        apps = apps.filter { $0.path != outcome.app.path }
        selectedAppIDs = selectedAppIDs.subtracting([outcome.id])
        onInstalledAppsChanged?()
    }

    func finishUninstall(_ summary: UninstallSummary) {
        lastUninstall = summary
        isStoppingUninstall = false
        uninstallState = .finished
        uninstallBatch.map(openTheOnlyApp)
        findQuittableApps()
        checkHomebrewRecords()
        recheckSystemFiles()
    }

    var hasRefusedApps: Bool {
        uninstallState == .finished && uninstallOutcomes.contains { !$0.isAppRemoved }
    }

    /// Back to the confirmation with only the apps that stayed, ticks kept and leftovers checked again.
    func retryRefusedApps() {
        guard hasRefusedApps, let finished = uninstallBatch else { return }
        let batch = finished.retrying(Set(uninstallOutcomes.filter { !$0.isAppRemoved }.map(\.id)))
            .updatingBundleStates(bundleState)
        // The state first, as in `openUninstall`.
        uninstallState = .confirming
        uninstallBatch = batch
        resetUninstallResults()
        // The apps an Undo put back are no longer listed here; what it left stays restorable in History.
        uninstallRecords = uninstallRecords.filter { $0.undo == nil }
        openTheOnlyApp(of: batch)
        checkLeftovers(of: batch)
    }

    /// Cancel before the uninstall, Done after it; a running batch always finishes.
    func closeUninstall() {
        guard !isUninstallBusy else { return }
        leftoverTask?.cancel()
        leftoverTask = nil
        dropAppsGoneSinceListed()
        uninstallState = .idle
        uninstallBatch = nil
        resetUninstallResults()
        resetUninstallUndo()
        resetSystemFiles()
        uninstallIcons = [:]
        resetOpenRows()
        // The page stays mounted under the task, so its list is read again here.
        if needsReload { loadIfNeeded() }
    }

    /// Apps the user moved in Finder while the task was open leave the list too.
    private func dropAppsGoneSinceListed() {
        let gone = Set((uninstallBatch?.items ?? []).filter { $0.bundleState == .gone }.map(\.id))
        guard apps.contains(where: { gone.contains($0.id) }) else { return }
        dropOlderScan()
        apps = apps.filter { !gone.contains($0.id) }
        selectedAppIDs = selectedAppIDs.subtracting(gone)
        onInstalledAppsChanged?()
    }

    private func resetUninstallResults() {
        uninstallOutcomes = []
        uninstallRequests = []
        quittableAppIDs = []
        homebrewRecords = [:]
    }

    #if DEBUG
    /// Canned state for previews and the snapshot renderer; nothing is scanned.
    func applySnapshotUninstall(
        apps fixtures: [InstalledApp],
        selected: Set<String>,
        batch: UninstallBatch? = nil,
        outcomes: [AppUninstallOutcome] = [],
        isRunning: Bool = false,
        quittable: Set<String> = [],
        homebrew: [String: HomebrewRecordStep] = [:],
        open: Set<String> = []
    ) {
        uninstallOpenKeys = open
        batch.map(openTheOnlyApp)
        batch?.items.forEach(openShortPathGroups)
        quittableAppIDs = quittable
        homebrewRecords = homebrew
        apps = fixtures
        loadState = .loaded
        selectedAppIDs = selected
        uninstallBatch = batch
        uninstallOutcomes = outcomes
        uninstallRunCount = batch?.items.count ?? 0
        let shown: UninstallState = isRunning ? .uninstalling : (outcomes.isEmpty ? .confirming : .finished)
        uninstallState = batch == nil ? .idle : shown
    }
    #endif

    // MARK: - Private

    private func performUpdateCheck() async {
        guard !apps.isEmpty else { return }
        checkingUpdates = true
        let snapshot = apps
        let report = await checker.checkAll(snapshot)
        guard !Task.isCancelled else {
            checkingUpdates = false
            return
        }
        apps = apps.map { app in
            guard let info = report.updates[app.id] else { return app }
            var updated = app
            updated.updateInfo = info
            return updated
        }
        hasCheckedUpdates = true
        checkingUpdates = false
        updateFeedback = report.summary
    }
}
