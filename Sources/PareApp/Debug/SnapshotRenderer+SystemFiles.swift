#if DEBUG
import Foundation
import PareCore

/// The system files guide: collapsed in Review, open in Result, and after the files were moved in Finder.
extension SnapshotRenderer {
    static var systemFilesScenes: [Scene] {
        [
            Scene(name: "06w-uninstall-system-files-review", destination: .apps) { store in
                showHarbor(store, guide: SnapshotFixtures.harborGuide())
            },
            Scene(name: "06x-uninstall-system-files-result", destination: .apps, height: 900) { store in
                showHarbor(store, outcomes: SnapshotFixtures.harborOutcomes, guide: SnapshotFixtures.harborGuide())
            },
            Scene(name: "06y-uninstall-system-files-gone", destination: .apps, height: 900) { store in
                showHarbor(store, outcomes: SnapshotFixtures.harborOutcomes, guide: SnapshotFixtures.harborGuide(ownedGone: true))
            },
        ]
    }

    private static func showHarbor(_ store: AppModelStore, outcomes: [AppUninstallOutcome] = [], guide: SystemFilesGuide) {
        store.apps.applySnapshotUninstall(
            apps: [SnapshotFixtures.harbor], selected: [], batch: SnapshotFixtures.harborBatch, outcomes: outcomes
        )
        store.apps.applySnapshotSystemFiles([SnapshotFixtures.harbor.id: guide])
    }
}

extension SnapshotFixtures {
    static let harbor = uninstallApp("Harbor VPN", bundleID: "com.northwind.harbor", megabytes: 96)

    private static let harborDaemon = root + "/Library/LaunchDaemons/com.northwind.harbor.daemon.plist"
    private static let harborHelper = root + "/Library/PrivilegedHelperTools/com.northwind.harbor.helper"
    private static let harborUpdater = root + "/Library/LaunchDaemons/com.northwind.updater.plist"
    private static let harborMenu = root + "/Library/LaunchAgents/com.northwind.harbor.menu.plist"

    /// Two files that are certainly Harbor's, one another app uses, one Pare can't place.
    static var harborItems: [SystemItem] {
        [
            SystemItem(path: harborDaemon, category: .launchDaemons, ownership: .owned, label: "com.northwind.harbor.daemon"),
            SystemItem(path: harborHelper, category: .privilegedHelpers, ownership: .owned, label: "com.northwind.harbor.helper"),
            SystemItem(
                path: harborUpdater, category: .launchDaemons, ownership: .shared(with: "Lumen Notes"), label: "com.northwind.updater"
            ),
            SystemItem(path: harborMenu, category: .launchAgents, ownership: .unsure, label: nil),
        ]
    }

    static var harborBatch: UninstallBatch {
        let id = harbor.bundleID ?? ""
        let system = harborItems.map {
            AppLeftover(path: $0.path, sizeBytes: megabyte / 256, category: $0.category, reportOnlyReason: "System file, needs an administrator")
        }
        let leftovers = [
            AppLeftover(path: uninstallPath("Caches/\(id)"), sizeBytes: 6 * megabyte, category: .caches),
            AppLeftover(path: uninstallPath("Application Support/\(id)"), sizeBytes: 2 * megabyte, category: .support),
        ] + system
        let empty = UninstallBatch(apps: [harbor])
        return empty.receiving(leftovers, forApp: harbor.id, batchID: empty.id)
    }

    static var harborOutcomes: [AppUninstallOutcome] {
        let item = harborBatch.items[0]
        let result = AppUninstallResult(
            trashed: [harbor.path] + item.tickedLeftovers.map(\.path), skipped: [], failed: [],
            transactionID: nil, undoSaveError: nil
        )
        return [AppUninstallOutcome(app: harbor, status: .finished(result), unticked: item.untickedLeftovers)]
    }

    /// Tidepool's daemon is its own; nothing proves whose the helper is, and no uninstaller was found.
    static var tidepoolGuide: SystemFilesGuide {
        let id = tidepool.bundleID ?? ""
        return SystemFilesGuide(items: [
            SystemItem(
                path: root + "/Library/LaunchDaemons/\(id).daemon.plist", category: .launchDaemons, ownership: .owned,
                label: "\(id).daemon"
            ),
            SystemItem(
                path: root + "/Library/PrivilegedHelperTools/\(id).helper", category: .privilegedHelpers, ownership: .unsure,
                label: nil
            ),
        ])
    }

    /// The daemon runs. Once the owned files are gone its job is still loaded, and the uninstaller went with the app.
    static func harborGuide(ownedGone: Bool = false) -> SystemFilesGuide {
        let uninstaller = VendorUninstaller(
            url: URL(fileURLWithPath: harbor.path + "/Contents/Resources/Harbor VPN Uninstaller.app")
        )
        return SystemFilesGuide(
            items: harborItems, gone: ownedGone ? [harborDaemon, harborHelper] : [], running: [harborDaemon],
            uninstaller: ownedGone ? nil : uninstaller
        )
    }
}
#endif
