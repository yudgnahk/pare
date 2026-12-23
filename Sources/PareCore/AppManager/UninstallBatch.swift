import Foundation

/// What happens to an app's data when the app is uninstalled.
public enum UninstallChoice: String, Sendable, CaseIterable {
    case keepData = "Keep data"
    case removeFoundData = "Remove found data"

    /// Whether this choice ticks `leftover` without a click on its own row.
    public func ticks(_ leftover: AppLeftover) -> Bool {
        guard !leftover.isReportOnly, !leftover.needsOwnTick else { return false }
        switch self {
        case .keepData: return leftover.category.uninstallRole == .disposable
        case .removeFoundData: return true
        }
    }
}

enum LeftoverUninstallRole: Sendable {
    case disposable
    case userData
    case ownTickOnly
}

extension AppLeftoverCategory {
    var uninstallRole: LeftoverUninstallRole {
        switch self {
        case .caches, .logs, .savedState: return .disposable
        // HTTP storage can hold sign-in cookies.
        case .support, .containers, .preferences, .webkit, .httpStorage, .cookies, .applicationScripts: return .userData
        case .groupContainers, .launchAgents, .launchDaemons, .privilegedHelpers, .other: return .ownTickOnly
        }
    }
}

extension AppLeftover {
    /// True for shared data and uncertain matches, which no choice ticks.
    public var needsOwnTick: Bool {
        isGroupContainer || !isSelectedByDefault || category.uninstallRole == .ownTickOnly
    }

    /// Short reason shown beside the checkbox, or nil when the choice decides.
    public var note: String? {
        if let reportOnlyReason { return reportOnlyReason }
        if let matchReason { return matchReason }
        guard needsOwnTick else { return nil }
        if isGroupContainer || category == .groupContainers { return "Shared with related apps" }
        return category == .launchAgents ? "May run a helper you still use" : "May belong to another app"
    }
}

/// One selected app with its choice and ticks.
public struct AppUninstallItem: Identifiable, Sendable {
    public let app: InstalledApp
    /// Set when the uninstall is already known to be refused.
    public let blockedReason: String?
    public let bundleState: AppBundleState
    public let choice: UninstallChoice
    /// Nil until this app's leftover check ends.
    public let leftovers: [AppLeftover]?
    /// Paths ticked by hand; nil while the choice decides.
    let customPaths: Set<String>?

    public var id: String { app.id }
    public var isChecked: Bool { leftovers != nil }
    public var isCustom: Bool { customPaths != nil }
    public var choiceTitle: String { isCustom ? "Custom" : choice.rawValue }
    public var tickedLeftovers: [AppLeftover] { (leftovers ?? []).filter(isTicked) }
    public var untickedLeftovers: [AppLeftover] { (leftovers ?? []).filter { !isTicked($0) } }

    /// False while nothing can be done for this app; an app that is gone needs a ticked leftover.
    public var canProceed: Bool {
        guard blockedReason == nil else { return false }
        switch bundleState {
        case .movable: return true
        case .needsAdministrator: return false
        case .gone: return !tickedLeftovers.isEmpty
        }
    }

    public var totalBytes: Int64 {
        guard canProceed else { return 0 }
        return tickedLeftovers.reduce(bundleState == .gone ? 0 : app.sizeBytes) { $0 + $1.sizeBytes }
    }

    public func isTicked(_ leftover: AppLeftover) -> Bool {
        guard !leftover.isReportOnly else { return false }
        return customPaths?.contains(leftover.path) ?? choice.ticks(leftover)
    }

    init(
        app: InstalledApp, blockedReason: String?, bundleState: AppBundleState = .movable,
        choice: UninstallChoice = .keepData, leftovers: [AppLeftover]? = nil, customPaths: Set<String>? = nil
    ) {
        self.app = app
        self.blockedReason = blockedReason
        self.bundleState = bundleState
        self.choice = choice
        self.leftovers = leftovers
        self.customPaths = customPaths
    }

    func with(choice: UninstallChoice) -> AppUninstallItem {
        copy(choice: choice, leftovers: leftovers, customPaths: nil)
    }

    /// Nil waits for a new check; ticks made by hand survive it.
    func with(leftovers: [AppLeftover]?) -> AppUninstallItem {
        copy(leftovers: leftovers, customPaths: customPaths)
    }

    func with(bundleState: AppBundleState) -> AppUninstallItem {
        copy(bundleState: bundleState, leftovers: leftovers, customPaths: customPaths)
    }

    /// Returning to exactly what the choice ticks drops "Custom".
    func with(leftoverPath path: String, ticked: Bool) -> AppUninstallItem {
        guard let leftovers, leftovers.contains(where: { $0.path == path && !$0.isReportOnly }) else { return self }
        let current = Set(tickedLeftovers.map(\.path))
        let next = ticked ? current.union([path]) : current.subtracting([path])
        let preset = Set(leftovers.filter(choice.ticks).map(\.path))
        return copy(leftovers: leftovers, customPaths: next == preset ? nil : next)
    }

    private func copy(
        bundleState: AppBundleState? = nil, choice: UninstallChoice? = nil, leftovers: [AppLeftover]?, customPaths: Set<String>?
    ) -> AppUninstallItem {
        AppUninstallItem(
            app: app, blockedReason: blockedReason, bundleState: bundleState ?? self.bundleState,
            choice: choice ?? self.choice, leftovers: leftovers, customPaths: customPaths
        )
    }
}

/// Other installed apps whose files must survive one app's uninstall.
public struct UninstallScope: Sendable, Equatable {
    public let otherBundleIDs: Set<String>
    public let otherCopyPaths: [String]
}

/// The apps in one uninstall sheet; every change returns a new batch with the same `id`.
public struct UninstallBatch: Identifiable, Sendable {
    public let id: UUID
    public let items: [AppUninstallItem]
    /// Apps removed earlier in this sheet; the data they left is still theirs.
    private let removedBundleIDs: Set<String>

    /// System apps are left out; repeated rows are listed once.
    public init(apps: [InstalledApp], blockedReason: (InstalledApp) -> String? = { _ in nil }) {
        var seen: Set<String> = []
        self.init(id: UUID(), items: apps.filter { !$0.isSystemApp && seen.insert($0.id).inserted }.map {
            AppUninstallItem(app: $0, blockedReason: blockedReason($0))
        }, removedBundleIDs: [])
    }

    private init(id: UUID, items: [AppUninstallItem], removedBundleIDs: Set<String>) {
        self.id = id
        self.items = items
        self.removedBundleIDs = removedBundleIDs
    }

    // MARK: - Reading

    public var isChecked: Bool { items.allSatisfy(\.isChecked) }
    public var canUninstall: Bool { isChecked && items.contains(where: \.canProceed) }
    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.totalBytes } }

    /// True when every app that could move is already gone, so only data is left to remove.
    public var cleansOnlyLeftovers: Bool {
        let open = items.filter { $0.blockedReason == nil }
        return !open.contains { $0.bundleState == .movable } && open.contains { $0.bundleState == .gone }
    }

    /// What the sheet asks before anything moves.
    public var question: String {
        guard cleansOnlyLeftovers else { return "Uninstall \(Self.names(items))?" }
        let gone = items.filter { $0.blockedReason == nil && $0.bundleState == .gone }
        let ready = gone.filter(\.canProceed)
        return "Clean leftovers of \(Self.names(ready.isEmpty ? gone : ready))?"
    }

    private static func names(_ items: [AppUninstallItem]) -> String {
        items.count == 1 ? items[0].app.name : "\(items.count) apps"
    }

    /// Label for the "All apps" control.
    public var choiceTitle: String {
        let titles = Set(items.map(\.choiceTitle))
        return titles.count == 1 ? titles.first ?? "Mixed" : "Mixed"
    }

    // MARK: - Changing

    public func applyingToAll(_ choice: UninstallChoice) -> UninstallBatch {
        UninstallBatch(id: id, items: items.map { $0.with(choice: choice) }, removedBundleIDs: removedBundleIDs)
    }

    public func setting(_ choice: UninstallChoice, forApp appID: String) -> UninstallBatch {
        updating(appID) { $0.with(choice: choice) }
    }

    public func settingLeftover(_ path: String, ticked: Bool, forApp appID: String) -> UninstallBatch {
        updating(appID) { $0.with(leftoverPath: path, ticked: ticked) }
    }

    /// Ignores a check started for another batch.
    public func receiving(_ leftovers: [AppLeftover], forApp appID: String, batchID: UUID) -> UninstallBatch {
        batchID == id ? updating(appID) { $0.with(leftovers: leftovers) } : self
    }

    /// Reads every bundle again; an app that changed state gets a new leftover check.
    public func updatingBundleStates(_ state: (InstalledApp) -> AppBundleState) -> UninstallBatch {
        UninstallBatch(id: id, items: items.map { item in
            let current = state(item.app)
            return current == item.bundleState ? item : item.with(leftovers: nil).with(bundleState: current)
        }, removedBundleIDs: removedBundleIDs)
    }

    /// Only `appIDs`, to be checked again: a copy removed meanwhile no longer holds their data.
    public func retrying(_ appIDs: Set<String>) -> UninstallBatch {
        UninstallBatch(
            id: id,
            items: items.filter { appIDs.contains($0.id) }.map { $0.with(leftovers: nil) },
            removedBundleIDs: removedBundleIDs.union(items.filter { !appIDs.contains($0.id) }.compactMap(\.app.bundleID))
        )
    }

    private func updating(_ appID: String, _ change: (AppUninstallItem) -> AppUninstallItem) -> UninstallBatch {
        UninstallBatch(id: id, items: items.map { $0.id == appID ? change($0) : $0 }, removedBundleIDs: removedBundleIDs)
    }

    // MARK: - Protecting other apps

    /// Selected apps still count as installed: any of them may be refused, and then it needs its files.
    public func scope(for app: InstalledApp, installedApps: [InstalledApp]) -> UninstallScope {
        let listed = Set(installedApps.map(\.path))
        let all = installedApps + items.map(\.app).filter { !listed.contains($0.path) }
        return UninstallScope(
            otherBundleIDs: Set(all.compactMap(\.bundleID)).union(removedBundleIDs)
                .subtracting([app.bundleID].compactMap { $0 }),
            otherCopyPaths: AppUninstaller.otherCopies(of: app, in: all)
        )
    }

    /// Built once before the first move, so a copy removed earlier in the batch still protects shared data.
    public func requests(installedApps: [InstalledApp]) -> [AppUninstallRequest] {
        guard isChecked else { return [] }
        return items.map {
            AppUninstallRequest(
                app: $0.app,
                isBundleGone: $0.bundleState == .gone,
                leftovers: $0.tickedLeftovers,
                unticked: $0.untickedLeftovers,
                otherCopyPaths: scope(for: $0.app, installedApps: installedApps).otherCopyPaths
            )
        }
    }
}
