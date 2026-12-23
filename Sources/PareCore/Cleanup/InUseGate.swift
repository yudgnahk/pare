import AppKit
import Foundation
import os

/// A running app, for matching `~/Library/Caches/<bundle id>` folders.
public struct RunningApp: Sendable, Equatable {
    public let bundleIdentifier: String
    public let name: String

    public init(bundleIdentifier: String, name: String) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
    }
}

public protocol RunningAppsProviding: Sendable {
    func runningApps() -> [RunningApp]
}

public struct WorkspaceRunningAppsProvider: RunningAppsProviding {
    public init() {}

    public func runningApps() -> [RunningApp] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            app.bundleIdentifier.map { RunningApp(bundleIdentifier: $0, name: app.localizedName ?? $0) }
        }
    }
}

/// Decides whether a cleanup item is in use by another process.
public enum InUseGate {
    static let sqliteFileSuffixes = [".db", ".sqlite", ".sqlite3", "-wal", "-shm", "-journal"]

    static let unavailableProjectHolder = "the project may be in use (open-file check unavailable)"
    static let unavailableAppSupportHolder = "application data may be in use (open-file check unavailable)"

    /// True for a holder that says nobody could check, not who has the item open.
    static func isUnverified(holder: String) -> Bool { holder.hasSuffix(" unavailable)") }

    /// The holder blocking `path`, or nil. With a snapshot, any open file at or under the path blocks it.
    /// Without one: incomplete downloads, SQLite under Caches, running-app cache folders, and any
    /// Application Support path fail closed; callers can also force fail-closed (directories, persona
    /// paths, project deps, version siblings). Everything else fails open.
    public static func holder(
        forPath path: String,
        snapshot: OpenFileSnapshot?,
        failClosedWithoutSnapshot: Bool = false,
        runningApps: () -> [RunningApp]
    ) -> String? {
        if let snapshot { return snapshot.holder(atOrUnder: path) }
        // A project's dev server keeps nothing open under `/library/caches/`, so the heuristics below would pass it.
        if failClosedWithoutSnapshot { return unavailableProjectHolder }

        let lower = path.lowercased()
        let name = URL(fileURLWithPath: lower).lastPathComponent
        if name.hasSuffix(".incomplete") {
            return "a download may still be in progress (open-file check unavailable)"
        }
        // App Support holds live sessions/databases; without lsof we cannot prove it is idle.
        if lower.contains("/library/application support/") {
            return unavailableAppSupportHolder
        }
        guard let caches = lower.range(of: "/library/caches/") else { return nil }
        if sqliteFileSuffixes.contains(where: { name.hasSuffix($0) }) {
            return "a cached database may be open (open-file check unavailable)"
        }
        let cacheFolder = lower[caches.upperBound...].split(separator: "/").first.map(String.init)
        guard let cacheFolder,
              let app = runningApps().first(where: { $0.bundleIdentifier.lowercased() == cacheFolder }) else { return nil }
        return "\(app.name) is running (open-file check unavailable)"
    }
}

/// Per-cleanup-batch state: the snapshot and app list are taken on first use, never per item, and the
/// snapshot is re-taken once it is older than `snapshotRefreshInterval` (a long batch must not trust it).
actor InUseBatchCheck {
    static let logger = Logger(subsystem: "Pare", category: "cleanup")
    /// How long one open-file snapshot is trusted before the next trash step takes a fresh one.
    static let snapshotRefreshInterval: TimeInterval = 30

    private let openFiles: any OpenFileSnapshotProviding
    private let runningAppsProvider: any RunningAppsProviding
    private let runningExecutables: any RunningExecutablesProviding
    /// Browser folders and DerivedData are recognised only under this home.
    private let home: URL
    private let log: @Sendable (String) -> Void
    private let now: @Sendable () -> Date
    private let refreshInterval: TimeInterval
    private var snapshot: OpenFileSnapshot??
    private var snapshotTakenAt: Date?
    private var apps: [RunningApp]?
    /// True once any snapshot in this batch was unavailable, so the result can say so.
    private(set) var snapshotWasUnavailable = false

    init(
        openFiles: any OpenFileSnapshotProviding,
        runningApps: any RunningAppsProviding,
        runningExecutables: any RunningExecutablesProviding = LibprocRunningExecutablesProvider(),
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        now: @escaping @Sendable () -> Date = { Date() },
        refreshInterval: TimeInterval = InUseBatchCheck.snapshotRefreshInterval,
        log: @escaping @Sendable (String) -> Void = { InUseBatchCheck.logger.notice("\($0, privacy: .public)") }
    ) {
        self.openFiles = openFiles
        self.runningAppsProvider = runningApps
        self.runningExecutables = runningExecutables
        self.home = home
        self.now = now
        self.refreshInterval = refreshInterval
        self.log = log
    }

    /// The holder of each blocked path, keyed by path; without a snapshot every path is blocked.
    func holdersFailingClosed(for paths: [String]) async -> [String: String] {
        var holders: [String: String] = [:]
        for path in paths {
            holders[path] = await holder(forPath: path, failClosedWithoutSnapshot: true)
        }
        return holders
    }

    func holder(
        forPath path: String, failClosedWithoutSnapshot: Bool = false, takesFreshSnapshot: Bool = false
    ) async -> String? {
        let isStale = snapshotTakenAt.map { now().timeIntervalSince($0) >= refreshInterval } ?? true
        if snapshot == nil || isStale || takesFreshSnapshot {
            let taken = await openFiles.snapshot()
            if taken == nil {
                snapshotWasUnavailable = true
                log("Open-file snapshot unavailable; directories, App Support, and risky cache items are held back")
            }
            snapshot = .some(taken)
            snapshotTakenAt = now()
        }
        // After the listing, which can take seconds: a browser or Xcode can start meanwhile.
        if let owner = await runningOwnerHolder(forPath: path) { return owner }
        if let listing = snapshot ?? nil, let holder = openProfileHolder(forPath: path, snapshot: listing) { return holder }
        return InUseGate.holder(
            forPath: path, snapshot: snapshot ?? nil, failClosedWithoutSnapshot: failClosedWithoutSnapshot
        ) {
            if let apps { return apps }
            let current = runningAppsProvider.runningApps()
            apps = current
            return current
        }
    }

    /// A browser the app list does not show (automation, headless) still has files of its profile open.
    private func openProfileHolder(forPath path: String, snapshot: OpenFileSnapshot) -> String? {
        guard let browser = ScanPolicy.browserStore(owning: URL(fileURLWithPath: path), home: home) else { return nil }
        return ScanPolicy.browserProfileFolders(of: browser, home: home).lazy
            .compactMap { snapshot.holder(atOrUnder: $0.path) }.first
            .map { "\($0), which has a \(browser.name) profile open" }
    }

    /// A running browser or Xcode keeps most of its folders without an open file, so the snapshot alone would let them go.
    /// Read again for every item: either can start in the middle of a clean.
    func runningOwnerHolder(forPath path: String) async -> String? {
        let url = URL(fileURLWithPath: path)
        if ScanPolicy.isXcodeDerivedData(url, home: home) {
            let executables = await runningExecutables.runningExecutablePaths()
            return XcodeActivity.current(runningApps: runningAppsProvider.runningApps(), executables: executables)?.openHolder
        }
        guard let browser = ScanPolicy.browserStore(owning: url, home: home) else { return nil }
        let running = Set(runningAppsProvider.runningApps().map { $0.bundleIdentifier.lowercased() })
        return browser.bundleIdentifiers.contains { running.contains($0.lowercased()) } ? browser.openHolder : nil
    }
}
