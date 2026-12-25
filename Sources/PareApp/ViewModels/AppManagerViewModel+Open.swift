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

    /// One app is the whole task, so its row starts opened; several start closed.
    func openTheOnlyApp(of batch: UninstallBatch) {
        guard batch.items.count == 1, let only = batch.items.first else { return }
        uninstallOpenKeys = uninstallOpenKeys.union([UninstallOpenKey.app(only.id)])
    }
}
