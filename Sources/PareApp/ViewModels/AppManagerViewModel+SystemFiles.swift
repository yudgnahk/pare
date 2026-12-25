import AppKit
import Foundation
import PareCore

/// How much of the system files guide one app row shows.
enum SystemFilesMode: Equatable {
    case hidden
    /// The app is still there: the warning, and its uninstaller when one was found.
    case review
    /// The app is gone: the files, the steps and their buttons.
    case result
    /// Files are moving or the app is back: the warning only, nothing to press.
    case quiet

    static func of(
        _ item: AppUninstallItem, outcome: AppUninstallOutcome?, state: AppManagerViewModel.UninstallState, isBack: Bool
    ) -> SystemFilesMode {
        guard item.hasSystemFiles else { return .hidden }
        if state == .uninstalling || state == .undoing || isBack { return .quiet }
        let isAppGone = outcome.map(\.isAppRemoved) ?? (item.bundleState == .gone)
        return isAppGone ? .result : .review
    }
}

/// A system files check whose answer is still wanted.
struct SystemFilesCheck: Equatable {
    let token = UUID()
    /// A first read sorts the files; a re-check only looks whether they are still there and running.
    let sortsFiles: Bool
}

extension AppManagerViewModel {
    /// Reads one app's system files off the main actor; the Review and its button never wait for this.
    func checkSystemFiles(of item: AppUninstallItem) {
        guard let batchID = uninstallBatch?.id else { return }
        guard item.hasSystemFiles, let leftovers = item.leftovers else {
            systemChecks = systemChecks.filter { $0.key != item.id }
            if systemGuides[item.id] != nil { systemGuides = systemGuides.filter { $0.key != item.id } }
            return
        }
        let (inspector, app, installed) = (systemFiles, item.app, apps)
        runSystemCheck(appID: item.id, batchID: batchID, sortsFiles: true) {
            await inspector.guide(for: app, leftovers: leftovers, installed: installed)
        }
    }

    /// When Pare becomes active or a run ends: what the user moved in Finder turns `Gone`. Classes are not read again.
    func recheckSystemFiles() {
        guard !isUninstallBusy, let batch = uninstallBatch else { return }
        let inspector = systemFiles
        for item in batch.items {
            // A newer re-check replaces an older one; a first read that is still running is never replaced.
            guard let guide = systemGuides[item.id], systemChecks[item.id]?.sortsFiles != true else { continue }
            let app = item.app
            runSystemCheck(appID: item.id, batchID: batch.id, sortsFiles: false) { await inspector.refreshed(guide, for: app) }
        }
    }

    private func runSystemCheck(
        appID: String, batchID: UUID, sortsFiles: Bool, _ read: @escaping @Sendable () async -> SystemFilesGuide?
    ) {
        let check = SystemFilesCheck(sortsFiles: sortsFiles)
        systemChecks = systemChecks.merging([appID: check]) { _, new in new }
        Task {
            let guide = await Task.detached(priority: .utility) { await read() }.value
            guard systemChecks[appID] == check else { return }
            systemChecks = systemChecks.filter { $0.key != appID }
            guard uninstallBatch?.id == batchID, systemGuides[appID] != guide else { return }
            systemGuides = guide.map { systemGuides.merging([appID: $0]) { _, new in new } }
                ?? systemGuides.filter { $0.key != appID }
        }
    }

    func resetSystemFiles() {
        systemChecks = [:]
        systemGuides = [:]
    }

    // MARK: - Buttons

    func systemFilesMode(of item: AppUninstallItem, outcome: AppUninstallOutcome?) -> SystemFilesMode {
        let isBack = UninstallTaskText.appsPutBack(uninstallRecords).contains(item.id)
        return SystemFilesMode.of(item, outcome: outcome, state: uninstallState, isBack: isBack)
    }

    /// Opens the vendor's uninstaller, only on this click and only if it is still the one that was shown.
    func openUninstaller(of item: AppUninstallItem) {
        let mode = currentSystemFilesMode(of: item)
        guard mode == .review || mode == .result, let offered = systemGuides[item.id]?.uninstaller else { return }
        let (inspector, app, batchID) = (systemFiles, item.app, uninstallBatch?.id)
        Task {
            let current = await Task.detached { inspector.uninstaller(for: app) }.value
            guard uninstallBatch?.id == batchID, !isUninstallBusy else { return }
            guard current == offered else {
                // It changed since it was shown: withdraw the offer instead of opening something else.
                recheckSystemFiles()
                return
            }
            openUninstallerApp(offered.url)
        }
    }

    /// Selects in Finder the files Pare is sure of, one window per folder; shared and unsure files are never passed.
    func showSystemFilesInFinder(of item: AppUninstallItem) {
        guard currentSystemFilesMode(of: item) == .result, let guide = systemGuides[item.id] else { return }
        for paths in guide.finderSelections {
            revealInFinder(paths.map { URL(fileURLWithPath: $0) })
        }
    }

    /// One file on its own row, for the user to look at before deciding.
    func showSystemFile(_ systemItem: SystemItem, of item: AppUninstallItem) {
        guard currentSystemFilesMode(of: item) == .result, systemGuides[item.id]?.items.contains(systemItem) == true else { return }
        revealInFinder([URL(fileURLWithPath: systemItem.path)])
    }

    func openLoginItemsSettings() {
        DiagnosticActionPerformer(reveal: { _ in }, showProcesses: { _ in }).perform(.openLoginItems)
    }

    /// Read from the task as it is now, not from the row that drew the button.
    private func currentSystemFilesMode(of item: AppUninstallItem) -> SystemFilesMode {
        guard let current = uninstallBatch?.items.first(where: { $0.id == item.id }) else { return .hidden }
        return systemFilesMode(of: current, outcome: uninstallOutcomes.first { $0.id == item.id })
    }

    #if DEBUG
    /// Canned guides for the snapshot renderer; nothing is read.
    func applySnapshotSystemFiles(_ guides: [String: SystemFilesGuide]) {
        systemGuides = guides
    }
    #endif
}
