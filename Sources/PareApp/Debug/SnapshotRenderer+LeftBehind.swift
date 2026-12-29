#if DEBUG
import PareCore
import SwiftUI

/// The lists below the Maintenance cards; tall, because the page scrolls.
extension SnapshotRenderer {
    static var leftBehindScenes: [Scene] {
        [
            Scene(name: "07d-left-behind", destination: .maintenance, height: 1520) { show($0) },
            Scene(name: "07e-left-behind-ejecting", destination: .maintenance, height: 1520) {
                show($0, ejecting: [SnapshotFixtures.idleDiskImage])
            },
            // As narrow as the window gets; its height would end above the lists.
            Scene(name: "07f-left-behind-smallest", destination: .maintenance, width: AppTheme.Window.minWidth, height: 1750) {
                show($0)
            },
            Scene(name: "07m-left-behind-commands-question", destination: .maintenance, prepare: askRemoval),
            Scene(name: "07n-left-behind-commands-question-largest-text", destination: .maintenance,
                  width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight, root: largestText(.maintenance),
                  prepare: askRemoval),
            Scene(name: "07o-left-behind-commands-moving", destination: .maintenance, height: 1520) {
                show($0, removing: Array(SnapshotFixtures.leftoverCommands.prefix(2)))
            },
            Scene(name: "07p-left-behind-commands-result", destination: .maintenance, height: 1520) {
                show($0, outcomes: SnapshotFixtures.leftoverOutcomes)
            },
            Scene(name: "08g-history-left-behind-commands", destination: .history) { store in
                store.history.applySnapshotTransactions([SnapshotFixtures.leftoverTransaction])
            },
        ]
    }

    /// Asked on the drawn page, as a click does, so the picture shows where the page scrolls to.
    private static func askRemoval(_ store: AppModelStore) {
        show(store)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            store.maintenance.leftBehind.requestRemoval()
        }
    }

    private static func show(
        _ store: AppModelStore, ejecting: [OpenDiskImage] = [], removing: [LeftoverCommandStatus] = [],
        outcomes: [LeftoverCommand.ID: LeftoverCommandOutcome] = [:]
    ) {
        store.maintenance.applySnapshot()
        store.maintenance.leftBehind.applySnapshot(
            images: SnapshotFixtures.openDiskImages, commands: SnapshotFixtures.leftoverCommands, ejecting: ejecting,
            removing: removing, outcomes: outcomes
        )
    }
}
#endif
