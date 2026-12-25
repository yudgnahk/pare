#if DEBUG
import PareCore
import SwiftUI

extension SnapshotRenderer {
    private typealias Coaching = PermissionCoachingModel.SnapshotState

    /// Both flows of the card, whatever macOS runs the renderer.
    private static let coachingVariants: [(suffix: String, state: Coaching)] = [
        ("", Coaching(status: .denied)),
        ("-27.3", Coaching(status: .denied, flow: .addManually)),
        ("-27.3-steps", Coaching(status: .denied, flow: .addManually, stepsOpen: true)),
    ]

    private static let stepsOutsideApplications = Coaching(
        status: .denied, flow: .addManually, stepsOpen: true, appLocation: .folder("~/Downloads")
    )

    private static func showResults(_ store: AppModelStore) {
        store.scan.applySnapshotResults(
            SnapshotFixtures.scanReportWithoutAccess, owners: SnapshotFixtures.ownerInputs, home: SnapshotFixtures.homeURL
        )
    }

    static var fullDiskAccessScenes: [Scene] {
        let perVariant = coachingVariants.flatMap { variant in
            [
                Scene(name: "01b-smart-scan-no-disk-access\(variant.suffix)", destination: .smartScan) { _ in
                    PermissionCoachingModel.snapshotOverride = variant.state
                },
                Scene(name: "03i-results-no-disk-access\(variant.suffix)", destination: .smartScan) { store in
                    PermissionCoachingModel.snapshotOverride = variant.state
                    showResults(store)
                },
                Scene(name: "09c-settings-no-disk-access\(variant.suffix)", destination: .settings) { _ in
                    PermissionCoachingModel.snapshotOverride = variant.state
                },
            ]
        }
        return perVariant + [
            Scene(
                name: "01b-smart-scan-no-disk-access-27.3-steps-smallest", destination: .smartScan,
                width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight
            ) { _ in
                PermissionCoachingModel.snapshotOverride = stepsOutsideApplications
            },
            Scene(
                name: "03i-results-no-disk-access-27.3-steps-smallest", destination: .smartScan,
                width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight
            ) { store in
                PermissionCoachingModel.snapshotOverride = stepsOutsideApplications
                showResults(store)
            },
            Scene(name: "03i-results-no-disk-access-27.3-steps-waiting", destination: .smartScan) { store in
                PermissionCoachingModel.snapshotOverride = stepsOutsideApplications
                showResults(store)
                store.tasks.setOutsideWork(OutsideWork.restoring)
            },
            Scene(name: "03k-results-unread-places-warning", destination: .smartScan) { store in
                PermissionCoachingModel.snapshotOverride = Coaching(status: .denied, bannerDismissed: true)
                showResults(store)
            },
            Scene(name: "03k-results-unread-places-access-on", destination: .smartScan) { store in
                showResults(store)
            },
            Scene(name: "09c-settings-disk-access-unclear-27.3", destination: .settings) { _ in
                PermissionCoachingModel.snapshotOverride = Coaching(status: .unknown, flow: .addManually)
            },
        ]
    }
}
#endif
