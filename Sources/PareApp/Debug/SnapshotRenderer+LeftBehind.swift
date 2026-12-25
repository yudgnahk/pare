#if DEBUG
import PareCore
import SwiftUI

/// The lists below the Maintenance cards; tall, because the page scrolls.
extension SnapshotRenderer {
    static var leftBehindScenes: [Scene] {
        [
            Scene(name: "07d-left-behind", destination: .maintenance, height: 1100) { show($0) },
            Scene(name: "07e-left-behind-ejecting", destination: .maintenance, height: 1100) {
                show($0, ejecting: [SnapshotFixtures.idleDiskImage])
            },
            // As narrow as the window gets; its height would end above the lists.
            Scene(name: "07f-left-behind-smallest", destination: .maintenance, width: AppTheme.Window.minWidth, height: 1400) {
                show($0)
            },
        ]
    }

    private static func show(_ store: AppModelStore, ejecting: [OpenDiskImage] = []) {
        store.maintenance.applySnapshot()
        store.maintenance.leftBehind.applySnapshot(
            images: SnapshotFixtures.openDiskImages, commands: SnapshotFixtures.leftoverCommands, ejecting: ejecting
        )
    }
}
#endif
