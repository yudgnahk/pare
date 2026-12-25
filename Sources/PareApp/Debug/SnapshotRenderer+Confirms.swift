#if DEBUG
import PareCore
import SwiftUI

extension SnapshotRenderer {
    private typealias Shell = @MainActor (AppModelStore) -> AnyView
    private static let smallest = CGSize(width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight)

    /// Questions that open in place: `07g` to `07l` on a Maintenance card, `08c` to `08f` in History.
    static var inlineConfirmScenes: [Scene] {
        [
            Scene(name: "07g-maintenance-confirm", destination: .maintenance, prepare: askPrune),
            Scene(name: "07h-maintenance-confirm-smallest", destination: .maintenance,
                  width: smallest.width, height: smallest.height, prepare: askPrune),
            Scene(name: "07i-maintenance-confirm-largest-text", destination: .maintenance,
                  width: smallest.width, height: smallest.height, sheet: largestText(.maintenance), prepare: askPrune),
            Scene(name: "07j-maintenance-confirm-busy", destination: .maintenance, sheet: busyShell(.maintenance), prepare: askPrune),
            Scene(name: "07k-maintenance-confirm-finder", destination: .maintenance) { store in
                store.maintenance.applySnapshot()
                ask(store, MaintenanceCatalog.restartFinder)
            },
            Scene(name: "07l-maintenance-confirm-tall-card", destination: .maintenance,
                  width: smallest.width, height: smallest.height, sheet: largestText(.maintenance)) { store in
                let reason = "macOS has not started it again yet."
                store.maintenance.applySnapshot(states: [MaintenanceCatalog.restartUniversalClipboard.id: .partlyDone(reason)])
                ask(store, MaintenanceCatalog.restartUniversalClipboard)
            },
            Scene(name: "08c-history-clear", destination: .history, prepare: askClear),
            Scene(name: "08d-history-clear-smallest", destination: .history,
                  width: smallest.width, height: smallest.height, prepare: askClear),
            Scene(name: "08e-history-clear-largest-text", destination: .history,
                  width: smallest.width, height: smallest.height, sheet: largestText(.history), prepare: askClear),
            Scene(name: "08f-history-clear-busy", destination: .history, sheet: busyShell(.history), prepare: askClear),
        ]
    }

    /// An error over each kind of bottom bar; `12h` to `12m`.
    static var errorNoticeScenes: [Scene] {
        [
            Scene(name: "12h-notice-over-quit-bar", destination: .processes, prepare: failOverQuitBar),
            Scene(name: "12i-notice-over-quit-bar-smallest", destination: .processes,
                  width: smallest.width, height: smallest.height, prepare: failOverQuitBar),
            Scene(name: "12j-notice-over-quit-bar-largest-text", destination: .processes,
                  width: smallest.width, height: smallest.height, sheet: largestText(.processes), prepare: failOverQuitBar),
            Scene(name: "12k-notice-over-clean-bar-smallest", destination: .smartScan,
                  width: smallest.width, height: smallest.height) { store in
                store.scan.applySnapshotResults(SnapshotFixtures.scanReport, owners: SnapshotFixtures.ownerInputs)
                store.tasks.show(.exclusionNotSaved(noPermission))
            },
            Scene(name: "12l-notice-over-task-footer", destination: .apps,
                  width: smallest.width, height: smallest.height) { store in
                store.apps.applySnapshotUninstall(
                    apps: SnapshotFixtures.uninstallApps, selected: SnapshotFixtures.uninstallSelection,
                    batch: SnapshotFixtures.uninstallBatch
                )
                store.tasks.show(.diagnosticsNotSaved(noPermission))
            },
            Scene(name: "12m-stranded-app-largest-text", destination: .history,
                  width: smallest.width, height: smallest.height, sheet: largestText(.history)) { store in
                store.history.applySnapshotTransactions(SnapshotFixtures.historyTransactions())
                store.tasks.show(strandedNotice)
            },
        ]
    }

    static var strandedNotice: ShellNotice {
        StrandedAppNotice.notice(for: [URL(fileURLWithPath: "/Users/you/Tidepool.app")], reveal: { _ in })
    }

    private static let noPermission = "You don’t have permission to save the file “exclusions.json” in the folder “Pare”."

    private static func askPrune(_ store: AppModelStore) {
        store.maintenance.applySnapshot(docker: LocalDockerEndpoint(context: "desktop-linux", host: "unix:///var/run/docker.sock"))
        ask(store, MaintenanceCatalog.dockerPrune)
    }

    /// Asked on the drawn page, as a click does, so the picture shows where the page scrolls to.
    private static func ask(_ store: AppModelStore, _ action: MaintenanceAction) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            store.maintenance.requestRun(action)
        }
    }

    private static func askClear(_ store: AppModelStore) {
        store.history.applySnapshotTransactions(SnapshotFixtures.historyTransactions())
        store.history.requestClear()
    }

    private static func failOverQuitBar(_ store: AppModelStore) {
        showTicked(store)
        store.processes.requestQuit()
        store.tasks.show(.exclusionNotSaved(noPermission))
    }

    private static func largestText(_ destination: AppDestination) -> Shell {
        { store in
            // Set inside the reader, so it wins over the stored zoom without writing to UserDefaults.
            let scale = DisplayScale(sizeClass: .compact, baseFactor: DisplayScale.compactBase, userZoom: TextZoomController.maxFactor)
            return AnyView(MainShellView(selection: .constant(destination), models: store).environment(\.pareDisplayScale, scale))
        }
    }

    /// A task that starts while the question is open.
    private static func busyShell(_ destination: AppDestination) -> Shell {
        { store in
            let flow = SnapshotTaskFlow(status: TaskStatus(
                destination: .homebrew, kind: .appUpdates, phase: .progress, label: "Upgrading 4 packages", fraction: 0.4
            ))
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                store.tasks.attach(flow)
            }
            // The center holds flows weakly; this closure keeps it for the picture.
            return AnyView(MainShellView(selection: .constant(destination), models: store, snapshotRoute: { _ in
                withExtendedLifetime(flow) { nil }
            }))
        }
    }
}
#endif
