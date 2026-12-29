import Combine
import Foundation
import PareCore

/// Owns every screen's view model, so lists, selections and running operations survive tab switches.
@MainActor
final class AppModelStore: ObservableObject {
    /// One coordinator for Smart Scan and the Disk Analyzer: one busy guard, and each refreshes after the other cleans.
    let cleanup: CleanupCoordinator
    let scan: ScanDashboardViewModel
    /// The Smart Scan clean on its task screen.
    let cleanTask: CleanTaskModel
    let disk: DiskAnalyzerViewModel
    /// The clean of the Disk Analyzer's tray on its task screen.
    let diskClean: CleanTaskModel
    let history: HistoryViewModel
    let apps = AppManagerViewModel()
    let homebrew: HomebrewManagerViewModel
    /// Every upgrade's task; it drives `homebrew`'s batch.
    let updates: UpdateTaskModel
    let maintenance = MaintenanceViewModel()
    let processes: ProcessMonitorViewModel
    /// Shared by the sidebar meter and Smart Scan so every disk readout agrees.
    let volume = VolumeUsageModel()
    /// Mirror of every task screen; flows attach here as their slices land.
    let tasks = TaskCenter()
    /// One list behind both Excluded Paths pages; a folder added there leaves the results at once.
    lazy var exclusions = ExclusionListViewModel(onAdded: { [weak scan] in scan?.applyExclusions(of: $0) })
    /// Behind both Project Scan Paths pages; the snapshot renderer swaps it.
    var projectPathStore = ProjectScanPathStore.shared
    private var pageActivityFeeds: [AnyCancellable] = []

    /// Injectable so the DEBUG snapshot renderer can run on an engine that never touches real files.
    init(
        cleanup: CleanupCoordinator? = nil, history: HistoryViewModel? = nil,
        processes: ProcessMonitorViewModel? = nil, homebrew: HomebrewManagerViewModel? = nil
    ) {
        let cleanup = cleanup ?? CleanupCoordinator()
        self.cleanup = cleanup
        self.homebrew = homebrew ?? HomebrewManagerViewModel()
        updates = UpdateTaskModel(homebrew: self.homebrew)
        self.processes = processes ?? ProcessMonitorViewModel()
        let scan = ScanDashboardViewModel(cleanup: cleanup)
        self.scan = scan
        let cleanTask = CleanTaskModel(cleanup: cleanup, scan: scan)
        self.cleanTask = cleanTask
        let disk = DiskAnalyzerViewModel(
            findingsProvider: { [scan] in scan.latestFindingsSnapshot },
            // Labels are the tail of a scan: the tray waits for them too.
            smartScanRunning: scan.$state.combineLatest(scan.$isLabelingCacheActivity)
                .map { $0 == .scanning || $1 }.eraseToAnyPublisher(),
            coordinator: cleanup
        )
        self.disk = disk
        let diskClean = CleanTaskModel(cleanup: cleanup, scan: scan, tray: disk)
        self.diskClean = diskClean
        // Every exclusion reaches the results through the scan model, so an open Review hears of each one here.
        scan.onExclusionsApplied = { [weak cleanTask, weak diskClean] in
            cleanTask?.applyExclusions(of: $0)
            diskClean?.applyExclusions(of: $0)
        }
        // A shell notice, because the row can be far below a banner at the top.
        scan.onExclusionFailed = { [weak tasks] in tasks?.show(.exclusionNotSaved($0)) }
        self.history = history ?? HistoryViewModel()
        self.processes.volumeUsage = { [volume] in volume.usage }
        apps.homebrew = self.homebrew
        apps.onInstalledAppsChanged = { [weak homebrew = self.homebrew] in homebrew?.markStale() }
        apps.onRecordNotRemoved = { [weak tasks] in tasks?.show(.homebrewRecordNotRemoved(app: $0, reason: $1)) }
        self.homebrew.onInstalledAppsChanged = { [weak apps] in apps?.markStale() }
        cleanup.addCompletionHandler { [volume, apps, history = self.history] in
            // A clean can remove an old app copy, and Undo can bring one back.
            apps.markStale()
            volume.refresh()
            // An open History would otherwise offer Restore on rows from before this clean or Undo.
            history.load()
        }
        // The record can hold an app or an old app copy.
        self.history.onRestored = { [weak apps] in apps?.markStale() }
        apps.restoreRecord = { [weak history = self.history] id, paths in
            await history?.restoreForTask(recordID: id, onlyPaths: paths) ?? .unreadable
        }
        tasks.attach(apps)
        tasks.attach(self.homebrew)
        tasks.attach(updates)
        tasks.attach(cleanTask)
        tasks.attach(diskClean)
        // The page under an update asked for in Apps stays mounted, so its list is read again here.
        updates.onClosed = { [weak apps] in if $0 == .apps { apps?.reloadAfterUpdates() } }
        apps.updateTaskOnPage = { [weak updates] in updates?.shownStatus.flatMap { $0.destination == .apps ? $0 : nil } }
        pageActivityFeeds = makePageActivityFeeds() + [connectBusyChecks()]
    }
}
