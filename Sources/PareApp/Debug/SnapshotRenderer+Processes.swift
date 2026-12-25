#if DEBUG
import PareCore
import SwiftUI

/// The Processes tab: a calm Mac, one short of memory, heavy swap, and readings macOS did not give.
extension SnapshotRenderer {
    static var processScenes: [Scene] {
        [
            Scene(name: "11-processes", destination: .processes) { show($0, SnapshotFixtures.calmReadings) },
            Scene(name: "11b-processes-pressure", destination: .processes) {
                show($0, SnapshotFixtures.pressureReadings, tree: SnapshotFixtures.heavyProcessTree)
            },
            Scene(name: "11d-processes-smallest", destination: .processes, width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight) {
                show($0, SnapshotFixtures.calmReadings)
            },
            Scene(name: "11e-processes-pressure-smallest", destination: .processes, width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight) {
                show($0, SnapshotFixtures.pressureReadings, tree: SnapshotFixtures.heavyProcessTree)
            },
            Scene(name: "11f-processes-unread", destination: .processes) { show($0, SnapshotFixtures.unreadReadings) },
            // The longest line under a verdict: two holders and a disk that is nearly full.
            Scene(name: "11g-processes-heavy-swap", destination: .processes) { store in
                store.processes.volumeUsage = {
                    VolumeUsage(name: "Macintosh HD", totalBytes: 245_000_000_000, availableBytes: LowDisk.limitBytes / 2)
                }
                show(store, SnapshotFixtures.heavySwapReadings, tree: SnapshotFixtures.heavyProcessTree)
            },
        ]
    }

    private static func show(
        _ store: AppModelStore, _ readings: [SystemVitalsReading], tree: ProcessTree = SnapshotFixtures.processTree
    ) {
        store.processes.applySnapshotTree(tree, expanded: SnapshotFixtures.processSnapshotExpanded, readings: readings)
    }
}
#endif
