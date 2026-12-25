import Foundation
import PareCore

// MARK: - Update and Update All

extension AppManagerViewModel {
    static let nothingToUpdate = "Nothing to update."

    /// By name, so the Review lists them the same way each time.
    var appsWithUpdate: [InstalledApp] {
        apps.filter { $0.updateInfo?.hasUpdate == true }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The update screen with one row; the app the user asked for is ticked even when it updates itself.
    func updateApp(_ app: InstalledApp) {
        requestUpdates(of: [app], isAll: false)
    }

    /// The update screen with every app that has an update now; casks that update themselves start unticked.
    func updateAll() {
        requestUpdates(of: appsWithUpdate, isAll: true)
    }

    private func requestUpdates(of targets: [InstalledApp], isAll: Bool) {
        // One at a time: a second click while Homebrew is asked does nothing.
        guard updatingAppIDs.isEmpty, !targets.isEmpty, let homebrew else { return }
        updateFeedback = nil
        guard !refuses(whileShown: shownUninstall) else { return }
        updatingAppIDs = Set(targets.map(\.id))
        isAskingForAllUpdates = isAll
        Task {
            let answer = await homebrew.planUpdates(of: targets)
            updatingAppIDs = []
            isAskingForAllUpdates = false
            // The uninstall task may have opened meanwhile, perhaps for one of these apps.
            guard uninstallBatch == nil else { return }
            switch answer {
            case .plan(let plan, _) where plan.items.isEmpty: updateFeedback = Self.nothingToUpdate
            case .plan(let plan, let state):
                let opened = homebrew.openUpdates(plan, state: state, tickingSelfUpdating: !isAll)
                if !opened { updateFeedback = HomebrewManagerViewModel.busyText }
            case .unavailable(let reason): updateFeedback = reason
            case .reviewWaiting: break
            }
        }
    }
}

// MARK: - One screen over Apps

extension AppManagerViewModel {
    /// The uninstall task while it holds Apps: Review, Progress or an unread Result.
    var shownUninstall: TaskStatus? {
        UninstallTaskText.status(
            batch: uninstallBatch, state: uninstallState, outcomes: uninstallOutcomes, records: uninstallRecords
        )
    }

    /// True when another task holds Apps; the request then does nothing and the shell says why.
    func refuses(whileShown shown: TaskStatus?) -> Bool {
        guard let shown else { return false }
        onRefusedRequest(shown.phase == .result ? BrewTaskText.closeFirst(shown.label) : BrewTaskText.finishFirst(shown.label))
        return true
    }
}

// MARK: - After the update screen closed

extension AppManagerViewModel {
    /// True when an app with an update is no longer the bundle that was listed.
    var updatedBundlesChanged: Bool {
        appsWithUpdate.contains { app in
            bundleVersion(app.path).map { $0.short != app.version || $0.build != app.buildVersion } ?? true
        }
    }

    /// Reads the list again when a bundle changed, so a finished app loses its Update badge.
    func reloadAfterUpdates() {
        if updatedBundlesChanged { markStale() }
        loadIfNeeded()
    }
}
