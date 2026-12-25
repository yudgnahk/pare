import Foundation

/// Where a group stands in the Review: what the choice decides, what needs its own tick, what Pare never moves.
public enum UninstallGroupSection: Sendable, CaseIterable {
    case trash
    case yourChoice
    case stays
}

/// What happens to a set of leftovers; every leftover has exactly one.
public enum UninstallGroupKind: Hashable, Sendable {
    case app
    case disposable
    case userData
    case backgroundHelper
    case shared
    case uncertain
    case systemFiles
    /// One group per reason Pare gives for only showing a path.
    case stays(reason: String)

    public var section: UninstallGroupSection {
        switch self {
        case .app, .disposable, .userData: return .trash
        case .backgroundHelper, .shared, .uncertain: return .yourChoice
        case .systemFiles, .stays: return .stays
        }
    }

    public var title: String {
        switch self {
        case .app: return "The app"
        case .disposable: return "Caches, logs, window state"
        case .userData: return "Settings and data"
        case .backgroundHelper: return "Background helper"
        case .shared: return "Shared with related apps"
        case .uncertain: return "Might belong to another app"
        case .systemFiles: return "System files"
        case .stays(let reason): return reason
        }
    }

    /// False for the bundle, which always moves, and for everything that stays.
    public var isTickable: Bool {
        switch self {
        case .app, .systemFiles, .stays: return false
        case .disposable, .userData, .backgroundHelper, .shared, .uncertain: return true
        }
    }

    fileprivate var order: Int {
        switch self {
        case .app: return 0
        case .disposable: return 1
        case .userData: return 2
        case .backgroundHelper: return 3
        case .shared: return 4
        case .uncertain: return 5
        case .systemFiles: return 6
        case .stays: return 7
        }
    }
}

public enum UninstallGroupTick: Sendable, Equatable {
    case on
    case off
    case mixed
}

/// One row of the grouped Review, with the leftovers behind it.
public struct UninstallGroup: Identifiable, Sendable {
    public let kind: UninstallGroupKind
    /// Empty for the bundle.
    public let members: [AppLeftover]
    /// Nil when nothing in the group can be ticked.
    public let tick: UninstallGroupTick?
    public let sizeBytes: Int64
    /// Warnings and hold reasons of the members, each once, shown without opening the group.
    public let notes: [String]

    public var id: String {
        if case .stays(let reason) = kind { return "stays:\(reason)" }
        return kind.title
    }
}

/// Sorts an app's leftovers into the groups of the Review; pure.
public enum UninstallGroups {
    static let signInNote = "Can hold sign-ins."
    static let keptByChoiceNote = "Kept by “\(UninstallChoice.keepData.rawValue)”."

    public static func kind(of leftover: AppLeftover) -> UninstallGroupKind {
        if let reason = leftover.reportOnlyReason {
            return reason == AppUninstaller.systemLaunchItemReason ? .systemFiles : .stays(reason: reason)
        }
        guard leftover.needsOwnTick else {
            return leftover.category.uninstallRole == .disposable ? .disposable : .userData
        }
        if leftover.category == .launchAgents { return .backgroundHelper }
        if leftover.isGroupContainer || leftover.category == .groupContainers { return .shared }
        return .uncertain
    }

    /// In reading order; empty groups are left out, and so is the bundle when it won't move.
    public static func groups(for item: AppUninstallItem) -> [UninstallGroup] {
        let byKind = Dictionary(grouping: item.leftovers ?? [], by: kind(of:))
        let leftoverGroups = byKind.map { kind, members in
            UninstallGroup(
                kind: kind, members: members, tick: tick(of: members, kind: kind, in: item),
                sizeBytes: members.reduce(0) { $0 + $1.sizeBytes }, notes: notes(of: members, kind: kind, in: item)
            )
        }.sorted { ($0.kind.order, $0.id) < ($1.kind.order, $1.id) }
        guard item.bundleState == .movable, item.blockedReason == nil else { return leftoverGroups }
        return [UninstallGroup(kind: .app, members: [], tick: .on, sizeBytes: item.app.sizeBytes, notes: [])] + leftoverGroups
    }

    private static func tick(of members: [AppLeftover], kind: UninstallGroupKind, in item: AppUninstallItem) -> UninstallGroupTick? {
        guard kind.isTickable else { return nil }
        let ticked = members.filter(item.isTicked).count
        if ticked == 0 { return .off }
        return ticked == members.count ? .on : .mixed
    }

    private static func notes(of members: [AppLeftover], kind: UninstallGroupKind, in item: AppUninstallItem) -> [String] {
        var seen: Set<String> = []
        // A stays group is named by its reason already.
        let own = kind.section == .stays && kind != .systemFiles
            ? [] : members.compactMap(\.note).filter { $0 != kind.title && seen.insert($0).inserted }
        switch kind {
        case .userData:
            let keptByChoice = !item.isCustom && item.choice == .keepData
            return [(keptByChoice ? keptByChoiceNote + " " : "") + signInNote] + own
        default:
            return own
        }
    }
}

extension AppUninstallItem {
    /// Another installed copy that keeps this app's data, or nil.
    public var otherCopyPath: String? {
        let prefix = AppUninstaller.sharedCopyPrefix(appName: app.name)
        return (leftovers ?? []).lazy.compactMap(\.reportOnlyReason).first { $0.hasPrefix(prefix) }
            .map { String($0.dropFirst(prefix.count)) }
    }

    /// Short count for a closed row: what would move now.
    public var summary: String {
        let count = tickedLeftovers.count
        let items = "\(count) item\(count == 1 ? "" : "s")"
        guard bundleState == .movable else { return items }
        return count == 0 ? "App only" : "App + \(items)"
    }
}

extension UninstallBatch {
    /// Ticks or unticks every member of one group, one path at a time, so "Custom" follows the same rule as a path tick.
    public func settingGroup(_ kind: UninstallGroupKind, ticked: Bool, forApp appID: String) -> UninstallBatch {
        guard kind.isTickable, let item = items.first(where: { $0.id == appID }) else { return self }
        let members = (item.leftovers ?? []).filter { UninstallGroups.kind(of: $0) == kind }
        return members.reduce(self) { $0.settingLeftover($1.path, ticked: ticked, forApp: appID) }
    }
}

/// Kept leftovers of one group in the Result.
public struct UninstallKeptGroup: Identifiable, Sendable {
    public let title: String
    public let kept: [AppUninstallSkip]

    public var id: String { title }
    /// Each reason once, in order.
    public var reasons: [String] {
        var seen: Set<String> = []
        return kept.map(\.reason).filter { seen.insert($0).inserted }
    }
}

extension UninstallGroups {
    static let otherKeptTitle = "Other"

    /// What stayed, grouped like the Review; a path the Review never listed lands in "Other".
    public static func keptGroups(_ kept: [AppUninstallSkip], leftovers: [AppLeftover]) -> [UninstallKeptGroup] {
        let kinds = Dictionary(leftovers.map { ($0.path, kind(of: $0)) }, uniquingKeysWith: { first, _ in first })
        let byKind = Dictionary(grouping: kept) { kinds[$0.path] }
        let known = byKind.compactMap { kind, skips in kind.map { (kind: $0, skips: skips) } }
            .sorted { ($0.kind.order, $0.kind.title) < ($1.kind.order, $1.kind.title) }
            .map { UninstallKeptGroup(title: $0.kind.title, kept: $0.skips) }
        let unlisted: UninstallGroupKind? = nil
        let other = byKind[unlisted].map { [UninstallKeptGroup(title: otherKeptTitle, kept: $0)] } ?? []
        return known + other
    }
}
