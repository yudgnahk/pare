#if DEBUG
import PareCore
import SwiftUI

/// The review picks above the opened Projects rows, in each state.
extension SnapshotRenderer {
    static var reviewPickScenes: [Scene] {
        [
            picks("03l-picks") { _ in },
            picks("03m-picks-one-ticked") { click(ReviewPicks.kindId("node_modules"), in: $0) },
            picks("03n-picks-all-held", allRecent: true) { _ in },
            picks("03o-picks-smallest", width: AppTheme.Window.minWidth) { click(ReviewPicks.kindId(".venv"), in: $0) },
            picks("03p-picks-pending") { $0.scan.applySnapshotLabelingCacheActivity() },
        ]
    }

    /// Every free dependency folder picked, then the clean's Review opened.
    static func openDependencyReview(_ store: AppModelStore) {
        showDependencies(store)
        click(ReviewPicks.allId, in: store)
        store.cleanTask.open()
    }

    private static func picks(
        _ name: String, allRecent: Bool = false, width: CGFloat = AppTheme.Window.defaultWidth,
        prepare: @escaping @MainActor (AppModelStore) -> Void
    ) -> Scene {
        Scene(name: name, destination: .smartScan, width: width, height: 1500) { store in
            showDependencies(store, allRecent: allRecent)
            store.scan.toggleCleanExpanded(.projects)
            prepare(store)
        }
    }

    private static func showDependencies(_ store: AppModelStore, allRecent: Bool = false) {
        store.scan.applySnapshotResults(
            SnapshotFixtures.dependencyReport, cacheActivity: SnapshotFixtures.cacheActivity,
            projectActivity: SnapshotFixtures.dependencyActivity(allRecent: allRecent),
            owners: SnapshotFixtures.dependencyOwners
        )
    }

    private static func click(_ pickId: String, in store: AppModelStore) {
        guard let section = store.scan.cleanSections.first(where: { $0.group == .projects }),
              let pick = store.scan.reviewPicks(for: section).first(where: { $0.id == pickId }) else { return }
        store.scan.togglePick(pick)
    }
}
#endif
