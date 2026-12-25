import Foundation
import PareCore

extension UninstallGroupKind {
    /// Members may belong to something else, so each path is its own decision and the group has no tick.
    var needsPathTicks: Bool { self == .shared || self == .uncertain }
}

/// How the groups that are ticked path by path open, and how many of their paths are drawn.
struct UninstallPathLists: Equatable {
    /// A group up to this size opens by itself.
    static let opensUpTo = 5
    static let step = CleanListing.defaultMaxRowsShown

    /// Keys that had their chance to open; a group the user closed stays closed after a new check.
    private(set) var offered: Set<String> = []
    private var limits: [String: Int] = [:]

    func limit(of key: String) -> Int { limits[key] ?? Self.step }

    func showingMore(of key: String) -> UninstallPathLists {
        var next = self
        next.limits = limits.merging([key: limit(of: key) + Self.step]) { _, new in new }
        return next
    }

    func offering(_ keys: Set<String>) -> UninstallPathLists {
        var next = self
        next.offered = offered.union(keys)
        return next
    }

    /// The first paths, and every ticked one behind them.
    static func shown(_ members: [AppLeftover], limit: Int, isTicked: (AppLeftover) -> Bool) -> [AppLeftover] {
        members.enumerated().filter { $0.offset < limit || isTicked($0.element) }.map(\.element)
    }
}
