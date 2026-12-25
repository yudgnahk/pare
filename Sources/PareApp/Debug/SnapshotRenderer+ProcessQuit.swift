#if DEBUG
import PareCore
import SwiftUI

/// Every state of the quit bar; `11c` selects them all.
extension SnapshotRenderer {
    private typealias Target = ProcessQuitRequest.Target

    static var processQuitScenes: [Scene] {
        let smallest = (width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight)
        let largestText: @MainActor (AppModelStore) -> AnyView = { shell($0, zoom: TextZoomController.maxFactor) }
        return [
            Scene(name: "11c-processes-quit", destination: .processes) { ask($0) },
            Scene(name: "11c1-processes-quit-smallest", destination: .processes, width: smallest.width, height: smallest.height) { ask($0) },
            Scene(name: "11c2-processes-quit-largest-text", destination: .processes, width: smallest.width, height: smallest.height,
                  sheet: largestText) { ask($0) },
            Scene(name: "11c3-processes-quit-three", destination: .processes) { store in
                showTicked(store)
                store.processes.toggleSelection(SnapshotFixtures.chromeProcess)
                store.processes.requestQuit()
            },
            // One row's Quit, with other rows ticked: only that row is asked about.
            Scene(name: "11c4-processes-quit-one-row", destination: .processes) { store in
                showTicked(store)
                store.processes.requestQuit(only: SnapshotFixtures.chromeProcess)
            },
            // A ticked row the search hides is still named.
            Scene(name: "11c5-processes-selected-hidden", destination: .processes) { store in
                showTicked(store)
                store.processes.query = "chrome"
            },
            Scene(name: "11c6-processes-quitting", destination: .processes) { store in
                showTicked(store)
                store.processes.update {
                    $0.quitting = ProcessQuitProgress(targets: $0.targets($0.selection), isForced: false)
                }
            },
            Scene(name: "11c7-processes-force-quit", destination: .processes) { askForce($0) },
            Scene(name: "11c8-processes-force-quit-largest-text", destination: .processes, width: smallest.width, height: smallest.height,
                  sheet: largestText) { askForce($0) },
            Scene(name: "11c9-processes-quit-problem", destination: .processes) { store in
                show(store, SnapshotFixtures.calmReadings)
                store.processes.quitResult = halfQuit
            },
            Scene(name: "11cA-processes-nothing-quit", destination: .processes) { store in
                show(store, SnapshotFixtures.calmReadings)
                store.processes.quitResult = ProcessQuitResult().adding([.init(target: slack, problem: .changed)])
            },
            Scene(name: "11cB-processes-quit-done", destination: .processes) { store in
                show(store, SnapshotFixtures.calmReadings)
                store.processes.quitResult = ProcessQuitResult().adding([.init(target: xcode, problem: nil)], freedBytes: 1_310 << 20)
            },
            Scene(name: "11cC-processes-busy", destination: .processes, sheet: busyShell, prepare: showTicked),
            // The task started while the question was open.
            Scene(name: "11cD-processes-busy-question-smallest", destination: .processes, width: smallest.width, height: smallest.height,
                  sheet: busyShell) { ask($0) },
            Scene(name: "11cE-processes-quit-long-names", destination: .processes, width: smallest.width, height: smallest.height) { store in
                askAboutLongNames(store)
            },
            Scene(name: "11cF-processes-quit-long-names-largest-text", destination: .processes, width: smallest.width, height: smallest.height,
                  sheet: largestText) { store in
                askAboutLongNames(store)
            },
        ]
    }

    private static let xcode = Target(id: SnapshotFixtures.xcodeProcess, name: "Xcode")
    private static let slack = Target(id: SnapshotFixtures.slackProcess, name: "Slack")

    private static var halfQuit: ProcessQuitResult {
        ProcessQuitResult().adding(
            [
                .init(target: xcode, problem: nil), .init(target: slack, problem: .stillRunning),
                .init(target: Target(id: SnapshotFixtures.chromeProcess, name: "Google Chrome"), problem: .refusedByMacOS)
            ],
            freedBytes: 1_310 << 20
        )
    }

    private static func ask(_ store: AppModelStore) {
        showTicked(store)
        store.processes.requestQuit()
    }

    private static func askForce(_ store: AppModelStore) {
        show(store, SnapshotFixtures.calmReadings)
        store.processes.quitResult = halfQuit
        store.processes.update { $0.forceQuitRequest = $0.makeRequest(targets: [slack]) }
    }

    private static func askAboutLongNames(_ store: AppModelStore) {
        showTicked(store)
        let names = ["Tidepool Render Service (Plugin Host, Background)", "harbor-content-indexer-for-shared-workspaces serve"]
        store.processes.update {
            $0.quitRequest = $0.makeRequest(targets: zip([xcode.id, slack.id], names).map { Target(id: $0, name: $1) })
        }
    }

    private static func busyShell(_ store: AppModelStore) -> AnyView {
        let flow = SnapshotTaskFlow(status: TaskStatus(
            destination: .homebrew, kind: .appUpdates, phase: .progress, label: "Upgrading 4 packages", fraction: 0.4
        ))
        store.tasks.attach(flow)
        // The center holds flows weakly; this closure keeps it for the picture.
        return AnyView(MainShellView(selection: .constant(.processes), models: store, snapshotRoute: { _ in
            withExtendedLifetime(flow) { nil }
        }))
    }
}
#endif
