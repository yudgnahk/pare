import Foundation
import AppKit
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
    /// App IDs currently running an in-app update (Homebrew cask upgrade).
    @Published var updatingAppIDs: Set<String> = []
    @Published var updateFeedback: String?

    // Uninstall flow
    @Published private(set) var selectedAppIDs: Set<String> = []
    @Published var uninstallState: UninstallState = .idle
    @Published var uninstallBatch: UninstallBatch?
    /// Filled one app at a time while the batch runs.
    @Published var uninstallOutcomes: [AppUninstallOutcome] = []
    @Published private(set) var lastUninstall: UninstallSummary?
    @Published var showUninstallSheet = false
    /// Refused apps whose own processes Pare may ask to quit.
    @Published var quittableAppIDs: Set<String> = []
    /// By app ID, for removed apps that Homebrew installed.
    @Published var homebrewRecords: [String: HomebrewRecordStep] = [:]

    /// Tells the Homebrew tab that its list is out of date.
    var onInstalledAppsChanged: (() -> Void)?
    var needsReload = false
    /// What the user confirmed; Quit and Continue runs exactly this again.
    var uninstallRequests: [AppUninstallRequest] = []

    // MARK: - Private

    private let inventory = AppInventory()
    private let checker = OutdatedChecker()
    private let uninstaller = AppUninstaller()
    private var scanTask: Task<Void, Never>?
    private var updateCheckTask: Task<Void, Never>?
    private var leftoverTask: Task<Void, Never>?
    private let leftoverFinder: LeftoverFinder
    let batchRunner: UninstallBatchRunner
    let bundleState: BundleStateReader
    let processQuitter: any BundleProcessQuitting
    let caskRecords: any CaskRecordCleaning
    let homebrewIsBusy: () -> Bool

    typealias LeftoverFinder = @Sendable (_ app: InstalledApp, _ otherBundleIDs: Set<String>, _ otherCopyPaths: [String]) -> [AppLeftover]

    typealias BundleStateReader = (InstalledApp) -> AppBundleState

    init(
        leftoverFinder: LeftoverFinder? = nil,
        batchRunner: UninstallBatchRunner = UninstallBatchRunner(),
        bundleState: BundleStateReader? = nil,
        processQuitter: any BundleProcessQuitting = BundleProcessQuitter(quitter: ProcessQuitter(signaller: AppProcessSignaller())),
        caskRecords: any CaskRecordCleaning = CaskRecordCleaner(),
        homebrewIsBusy: @escaping () -> Bool = { HomebrewActivity.shared.isChanging }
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
        loadState = .loading
        needsReload = false

        // Snapshot update results so a Refresh does not wipe the "Updates only" list.
        let previous = UpdateInfoMerger.Snapshot(apps: apps)
        let shouldRecheckUpdates = hasCheckedUpdates || showOnlyOutdated || !previous.byBundleID.isEmpty

        scanTask = Task {
            let found = await inventory.scan()
            guard !Task.isCancelled else { return }

            guard !found.isEmpty else {
                // An empty inventory means the scan itself failed (at minimum
                // /System/Applications always exists) — surface it instead of
                // showing a silent empty list.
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

    /// Opens the update channel for the app (MAS / Sparkle URL), or runs
    /// `brew upgrade --cask` when the app is Homebrew-managed.
    func updateApp(_ app: InstalledApp) {
        updateFeedback = nil

        // Homebrew casks can be upgraded in-place without leaving Pare.
        if app.isHomebrewManaged,
           let token = uninstaller.homebrewCaskToken(for: app) {
            guard !updatingAppIDs.contains(app.id) else { return }
            updatingAppIDs.insert(app.id)
            Task {
                defer { self.updatingAppIDs.remove(app.id) }
                do {
                    _ = try await BrewRunner.shared.run(["upgrade", "--cask", token, "--greedy"])
                    // Mark as up-to-date locally, then refresh inventory.
                    if let idx = self.apps.firstIndex(where: { $0.id == app.id }) {
                        self.apps[idx].updateInfo = nil
                    }
                    self.updateFeedback = "Updated \(app.name) via Homebrew"
                    self.onInstalledAppsChanged?()
                    // Soft refresh so size/version update without clearing the list filter.
                    let found = await inventory.scan()
                    let previous = UpdateInfoMerger.Snapshot(apps: self.apps)
                    self.apps = UpdateInfoMerger.merge(
                        scanned: found,
                        previous: previous,
                        clearing: app
                    )
                } catch {
                    self.updateFeedback = error.localizedDescription
                }
            }
            return
        }

        // MAS / Sparkle: open the store page or download URL.
        if let url = app.updateInfo?.updateURL {
            NSWorkspace.shared.open(url)
            updateFeedback = app.updateInfo?.channel == .mas
                ? "Opened Mac App Store for \(app.name)"
                : "Opened download page for \(app.name)"
            return
        }

        // Last resort: reveal the app so the user can open it (many Sparkle apps
        // check for updates on launch).
        NSWorkspace.shared.selectFile(app.path, inFileViewerRootedAtPath: "")
        updateFeedback = "No direct update link — revealed \(app.name) in Finder"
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
        openUninstallSheet([app])
    }

    func requestUninstallSelected() {
        openUninstallSheet(selectedApps)
    }

    private func openUninstallSheet(_ targets: [InstalledApp]) {
        guard uninstallState != .uninstalling else { return }
        let batch = UninstallBatch(apps: targets) { AppUninstaller.linkRefusal(for: $0)?.localizedDescription }
            .updatingBundleStates(bundleState)
        guard !batch.items.isEmpty else { return }
        uninstallBatch = batch
        resetUninstallResults()
        lastUninstall = nil
        uninstallState = .confirming
        showUninstallSheet = true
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

    private func updateBatch(_ change: (UninstallBatch) -> UninstallBatch) {
        guard uninstallState == .confirming else { return }
        uninstallBatch = uninstallBatch.map(change)
    }

    // MARK: - Running the uninstall

    func confirmUninstall() {
        guard canConfirmUninstall, let batch = uninstallBatch else { return }
        let requests = batch.requests(installedApps: apps)
        let runner = batchRunner
        uninstallRequests = requests
        uninstallState = .uninstalling
        Task {
            let outcomes = await runner.run(requests) { [weak self] outcome in
                await self?.record(outcome)
            }
            finishUninstall(UninstallSummary(outcomes))
        }
    }

    func record(_ outcome: AppUninstallOutcome) {
        uninstallOutcomes = uninstallOutcomes + [outcome]
        guard outcome.isAppRemoved else { return }
        apps = apps.filter { $0.path != outcome.app.path }
        selectedAppIDs = selectedAppIDs.subtracting([outcome.id])
        onInstalledAppsChanged?()
    }

    func finishUninstall(_ summary: UninstallSummary) {
        lastUninstall = summary
        uninstallState = .finished
        guard summary.needsReport || !managedAppsRemoved.isEmpty else { return closeUninstallSheet() }
        findQuittableApps()
        checkHomebrewRecords(closesWhenClean: !summary.needsReport)
    }

    var hasRefusedApps: Bool {
        uninstallState == .finished && uninstallOutcomes.contains { !$0.isAppRemoved }
    }

    /// Back to the confirmation with only the apps that stayed, ticks kept and leftovers checked again.
    func retryRefusedApps() {
        guard hasRefusedApps, let finished = uninstallBatch else { return }
        let batch = finished.retrying(Set(uninstallOutcomes.filter { !$0.isAppRemoved }.map(\.id)))
            .updatingBundleStates(bundleState)
        uninstallBatch = batch
        resetUninstallResults()
        uninstallState = .confirming
        checkLeftovers(of: batch)
    }

    /// Cancel before the uninstall, Done after it; a running batch always finishes.
    func closeUninstallSheet() {
        guard uninstallState != .uninstalling else { return }
        leftoverTask?.cancel()
        leftoverTask = nil
        dropAppsGoneSinceListed()
        uninstallState = .idle
        showUninstallSheet = false
        uninstallBatch = nil
        resetUninstallResults()
    }

    /// Apps the user moved in Finder while the sheet was open leave the list too.
    private func dropAppsGoneSinceListed() {
        let gone = Set((uninstallBatch?.items ?? []).filter { $0.bundleState == .gone }.map(\.id))
        guard apps.contains(where: { gone.contains($0.id) }) else { return }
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
        quittable: Set<String> = [],
        homebrew: [String: HomebrewRecordStep] = [:]
    ) {
        quittableAppIDs = quittable
        homebrewRecords = homebrew
        apps = fixtures
        loadState = .loaded
        selectedAppIDs = selected
        uninstallBatch = batch
        uninstallOutcomes = outcomes
        uninstallState = batch == nil ? .idle : (outcomes.isEmpty ? .confirming : .finished)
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
