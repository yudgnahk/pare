import Foundation
import PareCore

/// Names what is open in the uninstall task: an app's row, one of its groups, or a group of what it kept.
enum UninstallOpenKey {
    private static let separator = "\u{1F}"

    static func app(_ appID: String) -> String { appID }
    static func group(_ groupID: String, app appID: String) -> String { [appID, "group", groupID].joined(separator: separator) }
    static func kept(_ groupID: String, app appID: String) -> String { [appID, "kept", groupID].joined(separator: separator) }
}

extension AppManagerViewModel {
    func isOpen(_ key: String) -> Bool { uninstallOpenKeys.contains(key) }

    func toggleOpen(_ key: String) {
        uninstallOpenKeys = uninstallOpenKeys.symmetricDifference([key])
    }

    /// Few paths that need their own tick are shown at once; a long list waits for the user.
    func openShortPathGroups(of item: AppUninstallItem) {
        let groups = UninstallGroups.groups(for: item).filter(\.kind.needsPathTicks)
        let fresh = groups.map { (key: UninstallOpenKey.group($0.id, app: item.id), count: $0.members.count) }
            .filter { !uninstallPathLists.offered.contains($0.key) }
        uninstallOpenKeys = uninstallOpenKeys.union(fresh.filter { $0.count <= UninstallPathLists.opensUpTo }.map(\.key))
        uninstallPathLists = uninstallPathLists.offering(Set(fresh.map(\.key)))
    }

    func showMorePaths(of key: String) {
        uninstallPathLists = uninstallPathLists.showingMore(of: key)
    }

    func resetOpenRows() {
        uninstallOpenKeys = []
        uninstallPathLists = UninstallPathLists()
    }

    /// One app is the whole task, so its row starts opened; several start closed.
    func openTheOnlyApp(of batch: UninstallBatch) {
        guard batch.items.count == 1, let only = batch.items.first else { return }
        uninstallOpenKeys = uninstallOpenKeys.union([UninstallOpenKey.app(only.id)])
    }
}
