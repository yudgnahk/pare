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
        case done(trashed: Int, failed: Int, undoSaved: Bool = true)
        case error(String)

        static func == (lhs: UninstallState, rhs: UninstallState) -> Bool {
            switch (lhs, rhs) {
            case (.idle, .idle), (.confirming, .confirming), (.uninstalling, .uninstalling): return true
            case (.done(let t1, let f1, let u1), .done(let t2, let f2, let u2)): return t1 == t2 && f1 == f2 && u1 == u2
            case (.error(let a), .error(let b)): return a == b
            default: return false
            }
        }
    }

    // MARK: - Published state

    @Published var loadState: LoadState = .idle
    @Published var apps: [InstalledApp] = []
    @Published var searchText: String = ""
    @Published var hideSystemApps = false
    @Published var showOnlyOutdated = false
    @Published var sortField: SortField = .size
    @Published var sortAscending = false
    @Published var checkingUpdates = false
    /// True after the user has run at least one successful update check this session.
    @Published var hasCheckedUpdates = false
    @Published var uninstallState: UninstallState = .idle
    /// App IDs currently running an in-app update (Homebrew cask upgrade).
    @Published var updatingAppIDs: Set<String> = []
    @Published var updateFeedback: String?

    // Uninstall flow
    @Published var selectedApp: InstalledApp?
    @Published var pendingLeftovers: [AppLeftover] = []
    @Published var selectedLeftoverIDs: Set<UUID> = []
    @Published var showUninstallSheet = false
    /// True while leftovers for `selectedApp` are being sized; Uninstall stays disabled until it ends.
    @Published private(set) var checkingLeftovers = false

    // MARK: - Private

    private let inventory = AppInventory()
    private let checker = OutdatedChecker()
    private let uninstaller = AppUninstaller()
    private var scanTask: Task<Void, Never>?
    private var updateCheckTask: Task<Void, Never>?
    private var leftoverTask: Task<Void, Never>?
    private var leftoverRequestID = UUID()
    private let leftoverFinder: LeftoverFinder

    typealias LeftoverFinder = @Sendable (_ app: InstalledApp, _ otherBundleIDs: Set<String>, _ otherCopyPaths: [String]) -> [AppLeftover]

    init(leftoverFinder: LeftoverFinder? = nil) {
        let uninstaller = AppUninstaller()
        self.leftoverFinder = leftoverFinder ?? { app, otherBundleIDs, otherCopyPaths in
            uninstaller.findLeftovers(for: app, otherBundleIDs: otherBundleIDs, otherCopyPaths: otherCopyPaths)
        }
    }

    // MARK: - Computed

    var filteredApps: [InstalledApp] {
        var result = apps

        if hideSystemApps { result = result.filter { !$0.isSystemApp } }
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

    var totalSizeBytes: Int64 { apps.reduce(0) { $0 + $1.sizeBytes } }
    var outdatedCount: Int { apps.filter { $0.updateInfo?.hasUpdate == true }.count }
    var updateCheckCount: Int { apps.filter { !$0.isSystemApp && $0.bundleID != nil }.count }

    // MARK: - Actions

    func loadApps() {
        guard loadState != .loading else { return }
        loadState = .loading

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

    func requestUninstall(for app: InstalledApp) {
        leftoverTask?.cancel()
        selectedApp = app
        pendingLeftovers = []
        selectedLeftoverIDs = []
        checkingLeftovers = true
        uninstallState = AppUninstaller.linkRefusal(for: app).map { .error($0.localizedDescription) } ?? .confirming
        showUninstallSheet = true

        // Other installed IDs keep e.g. Chrome Canary's files out of Chrome's uninstall.
        let otherBundleIDs = Set(apps.compactMap(\.bundleID)).subtracting([app.bundleID].compactMap { $0 })
        let otherCopyPaths = AppUninstaller.otherCopies(of: app, in: apps)
        let requestID = UUID()
        leftoverRequestID = requestID
        let finder = leftoverFinder
        // Sizing and the VM walk can take seconds on a large app, so they run off the main actor.
        leftoverTask = Task {
            let found = await Task.detached(priority: .userInitiated) {
                finder(app, otherBundleIDs, otherCopyPaths)
            }.value
            guard !Task.isCancelled, leftoverRequestID == requestID else { return }
            pendingLeftovers = found
            selectedLeftoverIDs = Set(found.filter(\.isSelectedByDefault).map(\.id))
            checkingLeftovers = false
        }
    }

    func isLeftoverSelected(_ leftover: AppLeftover) -> Bool {
        selectedLeftoverIDs.contains(leftover.id)
    }

    func setLeftover(_ leftover: AppLeftover, selected: Bool) {
        guard !leftover.isReportOnly else { return }
        selectedLeftoverIDs = selected
            ? selectedLeftoverIDs.union([leftover.id])
            : selectedLeftoverIDs.subtracting([leftover.id])
    }

    var selectedLeftovers: [AppLeftover] {
        pendingLeftovers.filter { !$0.isReportOnly && selectedLeftoverIDs.contains($0.id) }
    }

    func confirmUninstall() {
        guard let app = selectedApp, !checkingLeftovers else { return }
        let chosen = selectedLeftovers
        let otherCopies = AppUninstaller.otherCopies(of: app, in: apps)
        uninstallState = .uninstalling
        Task {
            do {
                let result = try await uninstaller.uninstall(app: app, leftovers: chosen, otherCopyPaths: otherCopies)
                if result.trashed.contains(app.path) {
                    self.apps.removeAll { $0.path == app.path }
                }
                self.uninstallState = .done(
                    trashed: result.trashed.count,
                    failed: result.failed.count + result.skipped.count,
                    undoSaved: result.undoSaveError == nil
                )
                self.resetUninstallFlow()
            } catch {
                // Keep the sheet open so the user sees why nothing moved.
                self.uninstallState = .error(error.localizedDescription)
            }
        }
    }

    func cancelUninstall() {
        uninstallState = .idle
        resetUninstallFlow()
    }

    private func resetUninstallFlow() {
        leftoverTask?.cancel()
        leftoverTask = nil
        leftoverRequestID = UUID()
        checkingLeftovers = false
        showUninstallSheet = false
        selectedApp = nil
        pendingLeftovers = []
        selectedLeftoverIDs = []
    }

    // MARK: - Private

    private func performUpdateCheck() async {
        guard !apps.isEmpty else { return }
        checkingUpdates = true
        let snapshot = apps
        let updates = await checker.checkAll(snapshot)
        guard !Task.isCancelled else {
            checkingUpdates = false
            return
        }
        apps = apps.map { app in
            guard let id = app.bundleID, let info = updates[id] else { return app }
            var updated = app
            updated.updateInfo = info
            return updated
        }
        hasCheckedUpdates = true
        checkingUpdates = false
    }
}
