#if DEBUG
import PareCore
import SwiftUI

extension SnapshotRenderer {
    /// The task frame at the smallest window; `12` selects them all.
    static var taskFrameScenes: [Scene] {
        [
            taskScene("12a-task-review", phase: .review),
            taskScene("12b-task-progress", phase: .progress),
            taskScene("12c-task-result", phase: .result),
            Scene(
                name: "12d-sub-page", destination: .settings,
                width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight, sheet: subPageShell
            ) { $0.tasks.open(.exclusions, in: .settings) },
            Scene(
                name: "12e-shell-notice", destination: .apps,
                width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight
            ) { store in
                showApps(store)
                store.tasks.show(ShellNotice(
                    id: UUID(), text: "Pare still has a copy of Tidepool.app. Leaving Homebrew did not finish.",
                    action: ShellNoticeAction(title: "Show in Finder", run: {})
                ))
            },
            taskScene("12f-task-review-largest-text", phase: .review, zoom: TextZoomController.maxFactor),
            Scene(
                name: "12g-sidebar-marks", destination: .maintenance,
                width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight, sheet: sidebarMarksShell
            ) { store in
                // Through the real feed: the spinner on the selected row.
                store.maintenance.applySnapshot(states: [MaintenanceCatalog.restartFinder.id: .running])
            },
        ]
    }

    /// Every mark at once: problems, ring, needs answer, done, and the spinner from the page activity.
    private static func sidebarMarksShell(_ store: AppModelStore) -> AnyView {
        let flows = [
            TaskStatus(destination: .smartScan, kind: .clean, phase: .result, label: "38 of 41 cleaned", hasProblems: true),
            TaskStatus(destination: .apps, kind: .uninstall, phase: .progress, label: "Uninstalling 3 of 6", fraction: 0.4),
            TaskStatus(destination: .homebrew, kind: .brewBatch, phase: .review, label: "Uninstall 2 formulae", needsAnswer: true),
            TaskStatus(destination: .disk, kind: .diskReview, phase: .result, label: "4 folders cleaned"),
        ].map(SnapshotTaskFlow.init(status:))
        flows.forEach(store.tasks.attach)
        // The center holds flows weakly; this closure keeps them for the picture.
        return AnyView(MainShellView(selection: .constant(.maintenance), models: store, snapshotRoute: { _ in
            withExtendedLifetime(flows) { nil }
        }))
    }

    private static func showApps(_ store: AppModelStore) {
        store.apps.applySnapshotUninstall(apps: SnapshotFixtures.listedApps, selected: [])
    }

    private static func taskScene(_ name: String, phase: TaskPhase, zoom: CGFloat? = nil) -> Scene {
        Scene(
            name: name, destination: .apps, width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight,
            sheet: { taskShell($0, phase: phase, zoom: zoom) }, prepare: showApps
        )
    }

    /// The whole shell, so the route host and the hidden page are in the picture.
    private static func taskShell(_ store: AppModelStore, phase: TaskPhase, zoom: CGFloat?) -> AnyView {
        let flow = SnapshotTaskFlow(phase: phase)
        store.tasks.attach(flow)
        let shell = MainShellView(selection: .constant(.apps), models: store, snapshotRoute: { route in
            route == .task(.uninstall) ? AnyView(SnapshotTaskScreen(flow: flow)) : nil
        })
        guard let zoom else { return AnyView(shell) }
        // Set inside the reader, so it wins over the stored zoom without writing to UserDefaults.
        let scale = DisplayScale(sizeClass: .compact, baseFactor: DisplayScale.compactBase, userZoom: zoom)
        return AnyView(shell.environment(\.pareDisplayScale, scale))
    }

    private static func subPageShell(_ store: AppModelStore) -> AnyView {
        AnyView(MainShellView(selection: .constant(.settings), models: store, snapshotRoute: { route in
            route == .page(.exclusions) ? AnyView(SnapshotSubPage(onBack: {})) : nil
        }))
    }
}
#endif
