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
            Scene(name: "16d-notice-after-bottom-confirm", destination: .maintenance, width: width, height: height) { store in
                askPrune(store)
                showNotice(in: store)
            },
        ]
    }

    /// After the question has opened, as an error that arrives under it does.
    private static func showNotice(in store: AppModelStore) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            store.tasks.show(.exclusionNotSaved("You don’t have permission to save “exclusions.json”."))
        }
    }
}
#endif
