#if DEBUG
import PareCore
import SwiftUI

/// The grouped uninstall Review in each of its states, and the grouped Result.
extension SnapshotRenderer {
    static var uninstallGroupScenes: [Scene] {
        let (minWidth, minHeight) = (AppTheme.Window.minWidth, AppTheme.Window.minHeight)
        return [
            Scene(name: "06c-uninstall-review", destination: .apps, width: minWidth, height: minHeight) { store in
                showGrouped(store, batch: SnapshotFixtures.groupedBatch)
            },
            Scene(name: "06m-uninstall-review-paths", destination: .apps, height: 900) { store in
                showGrouped(store, batch: SnapshotFixtures.groupedCustomBatch, open: SnapshotFixtures.groupedOpenKeys)
            },
            Scene(
                name: "06n-uninstall-review-largest-text", destination: .apps, width: minWidth, height: minHeight,
                sheet: largestTextShell
            ) { store in
                showGrouped(store, batch: SnapshotFixtures.groupedBatch)
            },
            Scene(name: "06o-uninstall-review-states", destination: .apps, height: 1_020) { store in
                store.apps.applySnapshotUninstall(
                    apps: SnapshotFixtures.reviewStateApps, selected: [], batch: SnapshotFixtures.reviewStatesBatch,
                    open: SnapshotFixtures.reviewStatesOpenKeys
                )
            },
            Scene(name: "06p-uninstall-result-kept", destination: .apps, height: 1_000) { store in
                showGrouped(
                    store, batch: SnapshotFixtures.groupedBatch, outcomes: SnapshotFixtures.groupedOutcomes,
                    open: SnapshotFixtures.groupedKeptKeys
                )
            },
        ]
    }

    private static func showGrouped(
        _ store: AppModelStore, batch: UninstallBatch, outcomes: [AppUninstallOutcome] = [], open: Set<String> = []
    ) {
        store.apps.applySnapshotUninstall(
            apps: [SnapshotFixtures.tidepool], selected: [], batch: batch, outcomes: outcomes, open: open
        )
        store.apps.applySnapshotSystemFiles([SnapshotFixtures.tidepool.id: SnapshotFixtures.tidepoolGuide])
    }

    private static func largestTextShell(_ store: AppModelStore) -> AnyView {
        // Set inside the reader, so it wins over the stored zoom without writing to UserDefaults.
        let scale = DisplayScale(sizeClass: .compact, baseFactor: DisplayScale.compactBase, userZoom: TextZoomController.maxFactor)
        return AnyView(MainShellView(selection: .constant(.apps), models: store).environment(\.pareDisplayScale, scale))
    }
}
#endif
