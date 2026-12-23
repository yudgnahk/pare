import Foundation
import os

/// A leftover the uninstaller declined to trash, and why.
public struct AppUninstallSkip: Sendable, Equatable {
    public let path: String
    public let reason: String
}

public struct AppUninstallResult: Sendable {
    public let trashed: [String]
    public let skipped: [AppUninstallSkip]
    public let failed: [AppUninstallSkip]
    /// History record for undo; nil when nothing was trashed.
    public let transactionID: UUID?
    /// Set when the last History save failed, so Undo may miss some trashed items.
    public let undoSaveError: String?
    /// The user removed the app before; Pare moved only leftovers.
    public let bundleWasGone: Bool
    /// Suite folder the app left empty.
    public let emptiedFolder: String?

    public init(
        trashed: [String], skipped: [AppUninstallSkip], failed: [AppUninstallSkip], transactionID: UUID?,
        undoSaveError: String?, bundleWasGone: Bool = false, emptiedFolder: String? = nil
    ) {
        self.trashed = trashed
        self.skipped = skipped
        self.failed = failed
        self.transactionID = transactionID
        self.undoSaveError = undoSaveError
        self.bundleWasGone = bundleWasGone
        self.emptiedFolder = emptiedFolder
    }
}

public enum AppUninstallError: Error, LocalizedError, Equatable {
    case appRunning(String)
    case appInUse(app: String, holder: String)
    case appIsLink(app: String, target: String)
    case appExcluded(String)
    case exclusionsUnreadable
    case openFileCheckUnavailable
    case undoRecordUnavailable
    case needsAdministrator
    case appMissing(String)
    case appStillThere(String)
    case appListUnavailable(String)

    public var errorDescription: String? {
        switch self {
        case .appRunning(let name):
            return "Quit \(name) before uninstalling it."
        case .appInUse(let name, let holder):
            return "\(holder) is using \(name). Quit it before uninstalling."
        case .appIsLink(let name, let target):
            return "\(name) here is only a link to \(target), so nothing was removed."
        case .needsAdministrator:
            return "Needs an administrator. Move it to the Trash in Finder, then come back."
        case .appMissing(let name):
            return "\(name) is no longer there. Try again to clean its leftovers."
        case .appStillThere(let name):
            return "\(name) is still installed, so nothing was removed."
        case .appListUnavailable(let name):
            return "Pare can't tell whether \(name) was only moved, so nothing was removed. "
                + "Turn on Spotlight, or put the app back and uninstall it here."
        case .undoRecordUnavailable:
            return "Pare couldn't save an Undo record, so nothing was removed."
        case .appExcluded(let name):
            return "\(name) is in your exclusion list, so Pare won't remove it."
        case .exclusionsUnreadable:
            return "Pare couldn't read your exclusion list, so nothing was removed."
        case .openFileCheckUnavailable:
            return "Pare couldn't check which files are in use, so nothing was removed."
        }
    }
}

/// Scans for per-app leftover files and moves the app + leftovers to Trash.
/// Never permanently deletes — always moves to Trash and records an undoable transaction.
public struct AppUninstaller: Sendable {
    static let logger = Logger(subsystem: "Pare", category: "uninstall")
    static let systemLaunchItemReason = "System file, needs an administrator"
    static let excludedReason = "In your exclusion list"
    static let vmDataReason = "Holds VM disks; delete them yourself once you no longer need them"
    static let neverCleanReason = "Holds data Pare never removes"
    static let goneReason = "Already gone"
    static let vmUncheckedReason = "Too large or unreadable to check for VM disks"
    /// Only these leftover kinds are walked for nested VM bundles; caches and the like never hold one.
    static let vmBundleWalkCategories: Set<AppLeftoverCategory> = [.containers, .groupContainers, .support]

    let home: URL
    let systemLibrary: URL
    private let launchAgents: any LaunchAgentUnloading
    private let runningApps: any RunningAppsProviding
    private let openFiles: any OpenFileSnapshotProviding
    private let appCopies: any AppCopyLocating
    let installedApps: any AppIdentityListing
    private let exclusions: @Sendable () -> ExclusionList?
    private let trashItem: @Sendable (URL) throws -> URL?
    let transactionStore: CleanupTransactionStore
    private let vmWalkMaxEntries: Int

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemLibrary: URL = URL(fileURLWithPath: "/Library"),
        launchAgents: any LaunchAgentUnloading = LaunchctlAgentUnloader(),
        runningApps: any RunningAppsProviding = WorkspaceRunningAppsProvider(),
        openFiles: any OpenFileSnapshotProviding = LsofOpenFileSnapshotProvider(),
        appCopies: any AppCopyLocating = LaunchServicesAppCopyLocator(),
        installedApps: (any AppIdentityListing)? = nil,
        exclusions: (@Sendable () -> ExclusionList?)? = nil,
        trashItem: (@Sendable (URL) throws -> URL?)? = nil,
        transactionStore: CleanupTransactionStore = .shared,
        vmWalkMaxEntries: Int = ScanPolicy.vmBundleWalkMaxEntries
    ) {
        self.home = home
        self.systemLibrary = systemLibrary
        self.launchAgents = launchAgents
        self.runningApps = runningApps
        self.openFiles = openFiles
        self.appCopies = appCopies
        self.installedApps = installedApps ?? SystemAppIdentities(home: home)
        self.exclusions = exclusions ?? { try? ExclusionStore.shared.load() }
        self.trashItem = trashItem ?? Self.moveToSystemTrash
        self.transactionStore = transactionStore
        self.vmWalkMaxEntries = vmWalkMaxEntries
    }

    private static let moveToSystemTrash: @Sendable (URL) throws -> URL? = { url in
        var resultURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resultURL)
        return resultURL as URL?
    }

    var library: URL { home.appendingPathComponent("Library") }

    // MARK: - Discovery

    /// Paths of other installed apps sharing `app`'s bundle ID; their data is the same files.
    public static func otherCopies(of app: InstalledApp, in apps: [InstalledApp]) -> [String] {
        guard let id = app.bundleID?.lowercased() else { return [] }
        return apps.filter { $0.path != app.path && $0.bundleID?.lowercased() == id }.map(\.path)
    }

    /// `inventoryCopies` plus copies LaunchServices knows of, minus `app` itself, missing paths and Trash.
    func mergedOtherCopies(of app: InstalledApp, inventoryCopies: [String]) -> [String] {
        guard let bundleID = app.bundleID else { return inventoryCopies }
        // Case-sensitive on purpose: a mismatch only over-blocks, a false match would trash shared data.
        var seen: Set<String> = [ScanPolicy.physicalAppPath(app.path)]
        var merged: [String] = []
        for path in inventoryCopies where seen.insert(ScanPolicy.physicalAppPath(path)).inserted {
            merged.append(path)
        }
        for url in appCopies.appURLs(forBundleID: bundleID) {
            let path = url.standardizedFileURL.path
            guard FileManager.default.fileExists(atPath: path), !Self.isInTrash(path),
                  seen.insert(ScanPolicy.physicalAppPath(path)).inserted else { continue }
            merged.append(path)
        }
        return merged
    }

    static func isInTrash(_ path: String) -> Bool {
        URL(fileURLWithPath: path).pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    static func sharedCopyReason(appName: String, otherCopyPaths: [String]) -> String? {
        otherCopyPaths.first.map { "Shared with the copy of \(appName) at \($0)" }
    }

    /// Set when `app`'s row is only a symlink, so uninstalling it would leave the real bundle installed.
    public static func linkRefusal(for app: InstalledApp) -> AppUninstallError? {
        ScanPolicy.linkedAppBundle(forRow: app.path).map { .appIsLink(app: app.name, target: $0) }
    }

    /// Leftovers for `app`, matched on bundle-ID dot boundaries, plus unticked name matches. Files a more specific bundle ID in
    /// `otherBundleIDs` also claims are dropped, everything is report-only while another copy
    /// (from `otherCopyPaths` or LaunchServices) exists or the row is only a symlink, and symlinks are never offered.
    public func findLeftovers(
        for app: InstalledApp,
        otherBundleIDs: Set<String> = [],
        otherCopyPaths: [String] = []
    ) -> [AppLeftover] {
        guard let bundleID = app.bundleID, ScanPolicy.isUsableLeftoverBundleID(bundleID) else { return [] }
        let excluded = exclusions() ?? .empty
        let copies = mergedOtherCopies(of: app, inventoryCopies: otherCopyPaths)
        let linked = ScanPolicy.linkedAppBundle(forRow: app.path).map { "\(app.name) stays installed at \($0)" }
        let shared = linked ?? Self.sharedCopyReason(appName: app.name, otherCopyPaths: copies)
        let allowDerived = ScanPolicy.allowsDerivedLeftovers(bundleID: bundleID, appPath: app.path)
        var leftovers = exactNameLeftovers(bundleID: bundleID, excluded: excluded, shared: shared)

        let prefs = library.appendingPathComponent("Preferences")
        leftovers += namedItems(in: prefs, app: bundleID, others: otherBundleIDs, allowDerived: allowDerived) { url, match in
            makeLeftover(at: url, category: .preferences, selected: match == .exact, excluded: excluded, reportOnly: shared)
        }
        // A user agent is booted out before trashing, but it can still belong to a helper the user keeps.
        let agents = library.appendingPathComponent("LaunchAgents")
        leftovers += namedItems(in: agents, app: bundleID, others: otherBundleIDs, allowDerived: allowDerived) { url, _ in
            makeLeftover(at: url, category: .launchAgents, selected: false, excluded: excluded, reportOnly: shared)
        }
        let systemFolders: [(String, AppLeftoverCategory)] = [("LaunchAgents", .launchAgents), ("LaunchDaemons", .launchDaemons)]
        for (folder, category) in systemFolders {
            let directory = systemLibrary.appendingPathComponent(folder)
            leftovers += namedItems(in: directory, app: bundleID, others: otherBundleIDs, allowDerived: allowDerived) { url, _ in
                makeLeftover(at: url, category: category, excluded: excluded, reportOnly: Self.systemLaunchItemReason)
            }
        }
        leftovers += privilegedHelpers(
            for: app, bundleID: bundleID, others: otherBundleIDs, allowDerived: allowDerived, excluded: excluded
        )
        // Group containers match ID components anywhere in the name, so a generic ID would match too much.
        if allowDerived {
            leftovers += groupContainers(bundleID: bundleID, others: otherBundleIDs, excluded: excluded, shared: shared)
        }
        leftovers += weakLeftovers(
            for: app, bundleID: bundleID, otherBundleIDs: otherBundleIDs, excluded: excluded, shared: shared
        )
        leftovers += knownDataLeftovers(for: app, bundleID: bundleID, listed: leftovers, excluded: excluded, shared: shared)

        return leftovers.sorted { $0.category.rawValue < $1.category.rawValue }
    }

    private func exactNameLeftovers(bundleID: String, excluded: ExclusionList, shared: String?) -> [AppLeftover] {
        let exactNames: [(folder: String, name: String, category: AppLeftoverCategory)] = [
            ("Application Support", bundleID, .support),
            ("Caches", bundleID, .caches),
            ("Containers", bundleID, .containers),
            ("WebKit", bundleID, .webkit),
            ("HTTPStorages", bundleID, .httpStorage),
            ("Saved Application State", "\(bundleID).savedState", .savedState),
            ("Application Scripts", bundleID, .applicationScripts),
            ("Logs", bundleID, .logs),
            ("Cookies", "\(bundleID).binarycookies", .cookies),
        ]
        return exactNames.compactMap { entry in
            let url = library.appendingPathComponent(entry.folder).appendingPathComponent(entry.name)
            return makeLeftover(at: url, category: entry.category, excluded: excluded, reportOnly: shared)
        }
    }

    private func namedItems(
        in directory: URL,
        app bundleID: String,
        others: Set<String>,
        allowDerived: Bool,
        make: (URL, BundleIDNameMatch) -> AppLeftover?
    ) -> [AppLeftover] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        return names.sorted().compactMap { name in
            let match = ScanPolicy.bundleIDNameMatch(name, bundleID: bundleID)
            guard match == .exact || (allowDerived && match == .derived), name.lowercased().hasSuffix(".plist"),
                  !ScanPolicy.isLeftoverClaimedByOtherApp(name, bundleID: bundleID, otherBundleIDs: others, isGroupContainer: false)
            else { return nil }
            return make(directory.appendingPathComponent(name), match)
        }
    }

    private func groupContainers(bundleID: String, others: Set<String>, excluded: ExclusionList, shared: String?) -> [AppLeftover] {
        let directory = library.appendingPathComponent("Group Containers")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        return names.sorted().compactMap { name in
            guard ScanPolicy.groupContainerNameMatches(name, bundleID: bundleID),
                  !ScanPolicy.isLeftoverClaimedByOtherApp(name, bundleID: bundleID, otherBundleIDs: others, isGroupContainer: true)
            else { return nil }
            return makeLeftover(
                at: directory.appendingPathComponent(name),
                category: .groupContainers,
                isGroupContainer: true,
                excluded: excluded,
                reportOnly: shared
            )
        }
    }

    func makeLeftover(
        at url: URL,
        category: AppLeftoverCategory,
        isGroupContainer: Bool = false,
        selected: Bool? = nil,
        excluded: ExclusionList,
        reportOnly: String? = nil,
        matchReason: String? = nil
    ) -> AppLeftover? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType != .typeSymbolicLink else { return nil }
        let isDirectory = attributes[.type] as? FileAttributeType == .typeDirectory
        let size = isDirectory ? FileSystemUtils.directorySize(url: url) : ((attributes[.size] as? NSNumber)?.int64Value ?? 0)
        let reason = vmDataReason(for: url, category: category) ?? reportOnly ?? (excluded.blocksRemoval(of: url.path) ? Self.excludedReason : nil)
        return AppLeftover(
            path: url.path,
            sizeBytes: size,
            category: category,
            isGroupContainer: isGroupContainer,
            isSelectedByDefault: selected,
            reportOnlyReason: reason,
            matchReason: matchReason
        )
    }

    /// Set when trashing `url` would take VM disks or other never-clean data with it.
    private func vmDataReason(for url: URL, category: AppLeftoverCategory) -> String? {
        if ScanPolicy.isOrHoldsVMDisk(url, home: home) { return Self.vmDataReason }
        if Self.vmBundleWalkCategories.contains(category), isRealDirectory(url) {
            switch ScanPolicy.scanForVMBundle(at: url, maxEntries: vmWalkMaxEntries) {
            case .found: return Self.vmDataReason
            case .unknown: return Self.vmUncheckedReason
            case .clear: break
            }
        }
        let protected = ScanPolicy.isNeverCleanPath(url) || ScanPolicy.holdsNeverCleanLocation(url, home: home)
        return protected ? Self.neverCleanReason : nil
    }

    func isRealDirectory(_ url: URL) -> Bool {
        let type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
        return type == .typeDirectory
    }

    // MARK: - Uninstall

    /// Moves the app bundle, then each of `leftovers` the user kept ticked, to Trash.
    /// Every leftover is re-checked here and refused while another copy exists; a symlinked row, running or
    /// in-use app, unreadable exclusion list, missing open-file listing or unsaved undo record refuses
    /// the whole uninstall, and a leftover with anything open at or under it is skipped.
    public func uninstall(
        app: InstalledApp,
        leftovers: [AppLeftover],
        otherCopyPaths: [String] = []
    ) async throws -> AppUninstallResult {
        let (excluded, snapshot) = try await preflight(app)
        // Read before the bundle moves: LaunchServices still lists it as itself, and its names are there.
        let evidence = UninstallEvidence(
            excluded: excluded, snapshot: snapshot,
            shared: sharedReason(of: app, otherCopyPaths: otherCopyPaths),
            names: nameEvidence(for: app, leftovers: leftovers)
        )
        var history = UninstallHistory(appName: app.name, store: transactionStore)
        transactionStore.beginWriting(id: history.id)
        defer { transactionStore.endWriting(id: history.id) }
        do { try history.begin() } catch { throw AppUninstallError.undoRecordUnavailable }

        var items: [CleanupItem] = []
        do {
            items.append(try trash(path: app.path, size: app.sizeBytes, reason: "Uninstalled \(app.name)"))
        } catch {
            history.discard()
            return Self.bundleStayed(app, leftovers: leftovers, error: error)
        }
        history.record(items)

        let moved = await moveLeftovers(leftovers, of: app, evidence: evidence, after: items, history: &history)
        return AppUninstallResult(
            trashed: moved.items.map(\.originalPath),
            skipped: moved.skipped,
            failed: moved.failed,
            transactionID: history.id,
            undoSaveError: history.saveError,
            emptiedFolder: emptiedFolder(of: app)
        )
    }

    func sharedReason(of app: InstalledApp, otherCopyPaths: [String]) -> String? {
        Self.sharedCopyReason(
            appName: app.name, otherCopyPaths: mergedOtherCopies(of: app, inventoryCopies: otherCopyPaths)
        )
    }

    /// What was read before anything moved, for judging each leftover.
    struct UninstallEvidence {
        let excluded: ExclusionList
        let snapshot: OpenFileSnapshot
        let shared: String?
        let names: AppNameEvidence?
    }

    /// Re-checks each leftover and moves it to the Trash; `items` are the ones already in this History record.
    func moveLeftovers(
        _ leftovers: [AppLeftover], of app: InstalledApp, evidence: UninstallEvidence,
        after items: [CleanupItem], history: inout UninstallHistory
    ) async -> (items: [CleanupItem], skipped: [AppUninstallSkip], failed: [AppUninstallSkip]) {
        let screened = await screen(
            leftovers, of: app, excluded: evidence.excluded, shared: evidence.shared, names: evidence.names
        )
        var items = items
        var skipped = screened.skipped
        var failed: [AppUninstallSkip] = []
        // A stopped agent no longer holds its own files; the older listing is the safe fallback.
        let snapshot = screened.stoppedAgent ? (await openFiles.snapshot() ?? evidence.snapshot) : evidence.snapshot
        for leftover in screened.pending {
            if let holder = snapshot.holder(atOrUnder: leftover.path) {
                skipped.append(AppUninstallSkip(path: leftover.path, reason: "In use by \(holder)"))
                continue
            }
            do {
                items.append(try trash(path: leftover.path, size: leftover.sizeBytes, reason: "\(app.name) leftover: \(leftover.category.rawValue)"))
                history.record(items)
            } catch {
                failed.append(AppUninstallSkip(path: leftover.path, reason: error.localizedDescription))
            }
        }
        return (items, skipped, failed)
    }

    /// Leftovers stay while the app is still installed.
    private static func bundleStayed(_ app: InstalledApp, leftovers: [AppLeftover], error: Error) -> AppUninstallResult {
        AppUninstallResult(
            trashed: [],
            skipped: leftovers.map { AppUninstallSkip(path: $0.path, reason: "The app itself could not be moved to Trash") },
            failed: [AppUninstallSkip(path: app.path, reason: error.localizedDescription)],
            transactionID: nil,
            undoSaveError: nil
        )
    }

    /// Checks that refuse the whole uninstall before anything moves.
    private func preflight(_ app: InstalledApp) async throws -> (ExclusionList, OpenFileSnapshot) {
        if let refusal = Self.linkRefusal(for: app) { throw refusal }
        if EntryPresence(path: app.path) == .missing { throw AppUninstallError.appMissing(app.name) }
        if bundleState(of: app) == .needsAdministrator { throw AppUninstallError.needsAdministrator }
        let (excluded, snapshot) = try await sharedPreflight(app)
        // Helpers and CLI tools inside the bundle run under other bundle IDs, or none; lsof prints physical paths.
        if let holder = snapshot.holder(atOrUnder: ScanPolicy.physicalAppPath(app.path)) {
            throw AppUninstallError.appInUse(app: app.name, holder: holder)
        }
        return (excluded, snapshot)
    }

    /// Checks an app that is gone needs too: a bundle in the Trash can still be running.
    func sharedPreflight(_ app: InstalledApp) async throws -> (ExclusionList, OpenFileSnapshot) {
        if let bundleID = app.bundleID?.lowercased(),
           runningApps.runningApps().contains(where: { $0.bundleIdentifier.lowercased() == bundleID }) {
            throw AppUninstallError.appRunning(app.name)
        }
        guard let excluded = exclusions() else { throw AppUninstallError.exclusionsUnreadable }
        guard !excluded.blocksRemoval(of: app.path) else { throw AppUninstallError.appExcluded(app.name) }
        // Taken before anything moves: without it an open database would be trashed under its writer.
        guard let snapshot = await openFiles.snapshot() else { throw AppUninstallError.openFileCheckUnavailable }
        return (excluded, snapshot)
    }

    /// Splits `leftovers` into those still eligible and those refused, booting out user launch agents on the way.
    private func screen(
        _ leftovers: [AppLeftover],
        of app: InstalledApp,
        excluded: ExclusionList,
        shared: String?,
        names: AppNameEvidence?
    ) async -> (pending: [AppLeftover], skipped: [AppUninstallSkip], stoppedAgent: Bool) {
        var pending: [AppLeftover] = []
        var skipped: [AppUninstallSkip] = []
        var stoppedAgent = false
        for leftover in leftovers {
            if let reason = leftover.reportOnlyReason ?? shared ?? refusal(for: leftover, excluded: excluded)
                ?? nameRefusal(for: leftover, bundleID: app.bundleID, evidence: names) {
                skipped.append(AppUninstallSkip(path: leftover.path, reason: reason))
                continue
            }
            if leftover.category == .launchAgents {
                switch await launchAgents.unload(plistAt: URL(fileURLWithPath: leftover.path)) {
                case .unloaded:
                    stoppedAgent = true
                case .notLoaded:
                    break
                case .failed(let reason):
                    skipped.append(AppUninstallSkip(path: leftover.path, reason: "Launch agent still loaded (\(reason))"))
                    continue
                }
            }
            pending.append(leftover)
        }
        return (pending, skipped, stoppedAgent)
    }

    /// Why `leftover` must not be trashed now, or nil.
    private func refusal(for leftover: AppLeftover, excluded: ExclusionList) -> String? {
        guard ScanPolicy.isAppLeftoverLocation(leftover.path, home: home) else {
            return "Outside the folders Pare uninstalls from"
        }
        guard !ScanPolicy.hasSymbolicLinkComponent(atPath: leftover.path) else { return "Symbolic link" }
        guard FileManager.default.fileExists(atPath: leftover.path) else { return Self.goneReason }
        guard !excluded.blocksRemoval(of: leftover.path) else { return Self.excludedReason }
        return vmDataReason(for: URL(fileURLWithPath: leftover.path), category: leftover.category)
    }

    private func trash(path: String, size: Int64, reason: String) throws -> CleanupItem {
        let placement = try TrashedPlacement(moving: URL(fileURLWithPath: path), with: trashItem)
        return CleanupItem(
            originalPath: path,
            trashedPath: placement.path,
            sizeBytes: size,
            reason: reason,
            riskLevel: .review,
            trashedIdentity: placement.identity
        )
    }
}
