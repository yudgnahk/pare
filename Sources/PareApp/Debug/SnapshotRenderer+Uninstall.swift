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
                root: largestTextShell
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
        ] + uninstallPathTickScenes
    }

    /// Groups that are ticked path by path: few paths open by themselves, many wait for "Choose…".
    private static var uninstallPathTickScenes: [Scene] {
        let (minWidth, minHeight) = (AppTheme.Window.minWidth, AppTheme.Window.minHeight)
        let open = SnapshotFixtures.uncertainOpenKey
        return [
            Scene(name: "06z1-uninstall-few-ticked", destination: .apps, height: 900) { store in
                showGrouped(store, batch: SnapshotFixtures.fewTickedBatch)
            },
            Scene(name: "06z2-uninstall-many-closed", destination: .apps, width: minWidth, height: minHeight) { store in
                showGrouped(store, batch: SnapshotFixtures.manyPathsBatch(isTicked: true))
            },
            Scene(name: "06z3-uninstall-many-ticked", destination: .apps, height: 1_160) { store in
                showGrouped(store, batch: SnapshotFixtures.manyPathsBatch(isTicked: true), open: open)
            },
            Scene(
                name: "06z4-uninstall-many-largest-text", destination: .apps, width: minWidth, height: 1_400, root: largestTextShell
            ) { store in
                showGrouped(store, batch: SnapshotFixtures.manyPathsBatch(), open: open)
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
