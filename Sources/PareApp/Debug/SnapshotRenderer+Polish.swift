#if DEBUG
import SwiftUI

extension SnapshotRenderer {
    /// Small layout faults at the smallest window; `16a` onwards.
    static var polishScenes: [Scene] {
        let width = AppTheme.Window.minWidth
        let height = AppTheme.Window.minHeight
        return [
            Scene(name: "16a-sidebar-largest-text-settings", destination: .settings,
                  width: width, height: height, root: largestText(.settings)) { _ in },
            Scene(name: "16b-sidebar-largest-text-first", destination: .smartScan,
                  width: width, height: height, root: largestText(.smartScan)) { _ in },
            Scene(name: "16c-history-largest-text", destination: .history,
                  width: width, height: height, root: largestText(.history)) { store in
                store.history.applySnapshotTransactions(SnapshotFixtures.historyTransactions())
            },
        ]
    }
}
#endif
