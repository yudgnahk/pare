import AppKit
import Foundation
import PareCore

/// Homebrew's record of an app that was just removed.
enum HomebrewRecordStep: Equatable {
    case checking
    case removable(token: String, removesLoginItem: Bool = false)
    /// Homebrew could delete more than its record, so the user decides in the Homebrew tab.
    case listed
    case removing
    case removed
    case failed(String, token: String?)

    var token: String? {
        switch self {
        case .removable(let token, _): return token
        case .failed(_, let token): return token
        default: return nil
        }
    }

    var text: String {
        switch self {
        case .checking: return "Asking Homebrew…"
        case .removable(_, let removesLoginItem):
            return "Homebrew still lists this app." + (removesLoginItem ? " Removing it also removes its login item." : "")
        case .listed: return "Homebrew still lists this app. See the Homebrew tab."
        case .removing: return "Removing Homebrew's record…"
        case .removed: return "Homebrew's record is gone. If you restore the app, Homebrew won't update it."
        case .failed(let message, _): return message
        }
    }
}

// MARK: - Apps moved in Finder

extension AppManagerViewModel {
    /// Called when the user comes back to Pare, perhaps after moving an app in Finder.
    func recheckBundles() {
        guard uninstallState == .confirming, let batch = uninstallBatch else { return }
        let updated = batch.updatingBundleStates(bundleState)
        guard zip(batch.items, updated.items).contains(where: { $0.bundleState != $1.bundleState }) else { return }
        uninstallBatch = updated
        checkLeftovers(of: updated)
    }
}

// MARK: - Quit and continue

extension AppManagerViewModel {
    /// Finds which refused apps have processes of their own that Pare may ask to quit.
    func findQuittableApps() {
        let refused = uninstallOutcomes.filter { $0.refusal?.isAboutRunningApp == true }.map(\.app.path)
        let quitter = processQuitter
        let batchID = uninstallBatch?.id
        quittableAppIDs = []
        guard !refused.isEmpty else { return }
        Task {
            let found = await Task.detached { Set(refused.filter(quitter.canQuit)) }.value
            guard uninstallBatch?.id == batchID else { return }
            quittableAppIDs = found
        }
    }

    /// Asks the app to quit, then runs the same uninstall with all its checks again.
    func quitAndContinue(_ app: InstalledApp) {
        guard uninstallState == .finished, busyCheck() == nil, quittableAppIDs.contains(app.id),
              let request = uninstallRequests.first(where: { $0.app.id == app.id }),
              let refused = uninstallOutcomes.first(where: { $0.id == app.id }) else { return }
        uninstallRunCount = 1
        // The state first: the task status then goes straight from Result to Progress.
        uninstallState = .uninstalling
        uninstallOutcomes = uninstallOutcomes.filter { $0.id != app.id }
        Task {
            let result = await processQuitter.quit(appAt: app.path)
            if let problem = Self.quitProblem(result, app: app.name) {
                record(AppUninstallOutcome(
                    app: app, status: .refused(problem), refusal: refused.refusal, unticked: request.unticked
                ))
            } else {
                _ = await batchRunner.run([request]) { [weak self] outcome in await self?.record(outcome) }
            }
            finishUninstall(UninstallSummary(uninstallOutcomes))
        }
    }

    nonisolated static func quitProblem(_ result: BundleQuitResult, app: String) -> String? {
        switch result {
        case .quit, .nothingToQuit: return nil
        case .stillRunning(let names):
            return "\(names.first ?? "It") is still running. It may be waiting for you."
        case .usedByOthers(let names):
            // Its own program started from Terminal; "Paint is using Paint" would say nothing.
            guard names != [app] else { return "\(app) was started by another program. Quit it first." }
            // Named twice, because "it" could mean the app that Quit and Continue is about.
            guard names.count > 1 else { return "\(names.first ?? "A program") is using \(app). Quit \(names.first ?? "it") first." }
            return "\(names.joined(separator: ", ")) are using \(app). Quit them first."
        case .refused(let block): return "Pare can't quit it. \(block.reason)"
        case .unreadable: return "Pare couldn't read the list of processes."
        }
    }
}

extension AppUninstallError {
    var isAboutRunningApp: Bool {
        switch self {
        case .appRunning, .appInUse: return true
        default: return false
        }
    }
}

// MARK: - Homebrew's record

extension AppManagerViewModel {
    var managedAppsRemoved: [InstalledApp] {
        uninstallOutcomes.filter { $0.isAppRemoved && $0.app.isHomebrewManaged }.map(\.app)
    }

    /// Looks up what Homebrew still lists about the apps that were removed.
    func checkHomebrewRecords() {
        let removed = managedAppsRemoved.filter { homebrewRecords[$0.id] == nil }
        guard !removed.isEmpty, let batchID = uninstallBatch?.id else { return }
        homebrewRecords = removed.reduce(into: homebrewRecords) { $0[$1.id] = .checking }
        Task {
            for app in removed {
                let step = await readRecord(of: app)
                guard uninstallBatch?.id == batchID else { return }
                homebrewRecords[app.id] = step
            }
        }
    }

    private func readRecord(of app: InstalledApp) async -> HomebrewRecordStep? {
        do {
            switch try await caskRecords.state(forRemovedApp: app.path) {
            case .none: return nil
            case .removable(let token, let removesLoginItem): return .removable(token: token, removesLoginItem: removesLoginItem)
            case .listed: return .listed
            }
        } catch {
            return .failed("Pare couldn't ask Homebrew about this app.", token: nil)
        }
    }

    func removeHomebrewRecord(of app: InstalledApp) {
        guard uninstallState != .undoing, let token = homebrewRecords[app.id]?.token,
              let batchID = uninstallBatch?.id else { return }
        if let running = busyCheck() {
            homebrewRecords[app.id] = .failed(TaskBusyText.waiting(for: running), token: token)
            return
        }
        guard !homebrewIsBusy() else {
            homebrewRecords[app.id] = .failed(HomebrewManagerViewModel.busyText, token: token)
            return
        }
        homebrewRecords[app.id] = .removing
        Task {
            let step: HomebrewRecordStep
            do {
                try await caskRecords.removeRecord(token: token, forRemovedApp: app.path)
                step = .removed
            } catch let CaskRecordError.appRunning(name) {
                step = .failed(CaskRecordError.appRunning(name).localizedDescription, token: token)
            } catch let error as CaskRecordError {
                step = .failed(error.localizedDescription, token: nil)
            } catch {
                step = .failed("Homebrew could not remove its record.", token: token)
            }
            onInstalledAppsChanged?()
            guard uninstallBatch?.id == batchID else { return }
            homebrewRecords[app.id] = step
        }
    }
}

// MARK: - Updating

extension AppManagerViewModel {
    /// Homebrew updates the apps it installed; for others this opens the store or download page.
    func updateApp(_ app: InstalledApp) {
        updateFeedback = nil
        guard app.isHomebrewManaged, let homebrew else { return openUpdatePage(of: app) }
        // One at a time: a second answer must not replace the sheet the user is reading.
        guard updatingAppIDs.isEmpty else { return }
        updatingAppIDs = [app.id]
        Task {
            let answer = await homebrew.answer(forUpdateOf: app)
            updatingAppIDs = []
            switch answer {
            case .offer(let offer):
                // The uninstall task may have opened meanwhile, perhaps for this very app.
                guard uninstallBatch == nil else { return }
                if !homebrew.requestUpgrade(offer) { updateFeedback = HomebrewManagerViewModel.busyText }
            case .notACask: openUpdatePage(of: app)
            case .unavailable(let reason): updateFeedback = reason
            case .reviewWaiting: break
            }
        }
    }

    private func openUpdatePage(of app: InstalledApp) {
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
}

// MARK: - Staying in step with the Homebrew tab

extension AppManagerViewModel {
    /// The list may be wrong after a change elsewhere; it is read again when the tab opens.
    func markStale() { needsReload = loadState != .idle }

    func loadIfNeeded() {
        guard loadState == .idle || needsReload, uninstallBatch == nil else { return }
        loadApps()
    }
}
