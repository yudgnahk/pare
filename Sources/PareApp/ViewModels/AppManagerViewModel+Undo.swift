import Foundation
import PareCore

// MARK: - Stop

extension AppManagerViewModel {
    /// Files move, out or back; the task can't be left or replaced.
    var isUninstallBusy: Bool { uninstallState == .uninstalling || uninstallState == .undoing }

    /// One app is never cut short, so a run of one has nothing to stop.
    var offersStop: Bool { uninstallState == .uninstalling && uninstallRunCount > 1 }

    /// False on the last app: there is no app left to stop before.
    var canStopUninstall: Bool {
        offersStop && !isStoppingUninstall && uninstallOutcomes.count < uninstallRunCount - 1
    }

    /// The app that is moving finishes; the rest are not started.
    func stopUninstall() {
        guard canStopUninstall else { return }
        stopFlag.set()
        isStoppingUninstall = true
    }
}

// MARK: - Undo

extension AppManagerViewModel {
    var canUndoUninstall: Bool { uninstallState == .finished && uninstallRecords.contains(where: \.canUndo) }

    /// Why Undo has to wait, or nil.
    var undoBlocker: String? {
        if let running = busyCheck() { return TaskBusyText.waiting(for: running) }
        // Homebrew deletes for good an app that comes back while it removes its record.
        return homebrewIsBusy() || homebrewRecords.values.contains(.removing) ? HomebrewManagerViewModel.busyText : nil
    }

    func keepUndoRecord(of outcome: AppUninstallOutcome) {
        guard let result = outcome.result, let id = result.transactionID, !result.trashed.isEmpty,
              !uninstallRecords.contains(where: { $0.id == id }) else { return }
        uninstallRecords = uninstallRecords + [UninstallRecord(id: id, appID: outcome.id, itemCount: result.trashed.count)]
    }

    func resetUninstallUndo() {
        uninstallRecords = []
        undoQueue = []
        removedApps = [:]
        isStoppingUninstall = false
        uninstallRunCount = 0
    }

    /// Puts back every record of this task, newest first, through History's restore.
    func undoUninstall() {
        guard canUndoUninstall, undoBlocker == nil else { return }
        let queue = uninstallRecords.reversed().filter(\.canUndo)
        uninstallRunCount = queue.count
        dropOlderScan()
        // The state first: the task status then goes straight from Result to Progress.
        uninstallState = .undoing
        undoQueue = queue.map(\.id)
        Task {
            for record in queue {
                let restore = await restoreRecord(record.id, record.retryPaths)
                uninstallRecords = uninstallRecords.map { $0.id == record.id ? $0.receiving(restore) : $0 }
                undoQueue = undoQueue.filter { $0 != record.id }
            }
            finishUndo()
        }
    }

    private func finishUndo() {
        let back = Set(uninstallRecords.filter(\.isAppBack).map(\.appID))
        let listed = Set(apps.map(\.path))
        apps = apps + back.subtracting(listed).sorted().compactMap { removedApps[$0] }
        // Homebrew's record of an app that is back is no leftover; a removed record stays said.
        homebrewRecords = homebrewRecords.filter { !back.contains($0.key) || $0.value == .removed }
        uninstallState = .finished
        onInstalledAppsChanged?()
        if loadState == .loaded { loadApps() }
    }

    #if DEBUG
    /// Canned Stop and Undo states for the snapshot renderer, on top of `applySnapshotUninstall`.
    func applySnapshotUndo(records: [UninstallRecord] = [], queue: [UUID] = [], isStopping: Bool = false) {
        uninstallRecords = records
        isStoppingUninstall = isStopping
        guard !queue.isEmpty else { return }
        uninstallRunCount = records.count
        uninstallState = .undoing
        undoQueue = queue
    }
    #endif
}
