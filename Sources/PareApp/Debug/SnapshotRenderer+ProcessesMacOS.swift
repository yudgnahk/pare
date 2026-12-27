#if DEBUG
import PareCore
import SwiftUI

/// The line for macOS's own processes: hidden, shown, busy, with the keyboard, over the quit bar and with the largest text.
extension SnapshotRenderer {
    static var processMacOSScenes: [Scene] {
        let smallest = (width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight)
        return [
            Scene(name: "11R1-processes-macos-hidden", destination: .processes) { showMacOS($0) },
            Scene(name: "11R2-processes-macos-shown", destination: .processes) {
                showMacOS($0)
                $0.processes.toggleMacOS()
            },
            Scene(name: "11R3-processes-macos-busy", destination: .processes) { showMacOS($0, isBusy: true) },
            Scene(name: "11R4-processes-macos-busy-smallest", destination: .processes, width: smallest.width, height: smallest.height) {
                showMacOS($0, isBusy: true)
            },
            Scene(name: "11R5-processes-macos-largest-text-smallest", destination: .processes, width: smallest.width, height: smallest.height,
                  root: { shell($0, zoom: TextZoomController.maxFactor) }) { showMacOS($0, isBusy: true) },
            // Tall enough to see the line under the rows.
            Scene(name: "11R6-processes-macos-largest-text", destination: .processes, width: smallest.width, height: 1_400,
                  root: { shell($0, zoom: TextZoomController.maxFactor) }) { showMacOS($0, isBusy: true) },
            Scene(name: "11R7-processes-macos-focus", destination: .processes,
                  root: { AnyView(shell($0).environment(\.snapshotFocusesMacOSLine, true)) }) { showMacOS($0, isBusy: true) },
            Scene(name: "11R8-processes-macos-question", destination: .processes) {
                showMacOS($0, isBusy: true)
                $0.processes.toggleSelection(SnapshotFixtures.xcodeProcess)
                $0.processes.requestQuit()
            },
        ]
    }

    private static func showMacOS(_ store: AppModelStore, isBusy: Bool = false) {
        store.processes.applySnapshotTree(
            SnapshotFixtures.macOSProcessTree(isBusy: isBusy), expanded: [], readings: SnapshotFixtures.calmReadings
        )
    }
}
#endif
