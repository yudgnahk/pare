#if DEBUG
import PareCore
import SwiftUI

/// Every quit question over the task it is about, and as a notice where no task screen can show it; `15a` to `15h`.
extension SnapshotRenderer {
    private static let smallest = CGSize(width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight)
    private static let brewHost = QuitQuestion.Host(destination: .homebrew, kind: .brewBatch)

    static var quitScenes: [Scene] {
        [
            Scene(name: "15a-quit-homebrew-working", destination: .homebrew) { runHomebrew($0, asking: .homebrewWorking) },
            Scene(name: "15a1-quit-homebrew-working-smallest", destination: .homebrew,
                  width: smallest.width, height: smallest.height) { runHomebrew($0, asking: .homebrewWorking) },
            Scene(name: "15a2-quit-homebrew-working-largest-text", destination: .homebrew,
                  width: smallest.width, height: smallest.height, root: largestText) { runHomebrew($0, asking: .homebrewWorking) },
            Scene(name: "15b-quit-clean", destination: .smartScan) { clean($0, asking: .movingFiles) },
            Scene(name: "15b1-quit-clean-smallest", destination: .smartScan,
                  width: smallest.width, height: smallest.height) { clean($0, asking: .movingFiles) },
            Scene(name: "15c-quit-homebrew-not-stopped-smallest", destination: .homebrew,
                  width: smallest.width, height: smallest.height, prepare: notStopped),
            Scene(name: "15d-quit-when-done-smallest", destination: .smartScan,
                  width: smallest.width, height: smallest.height) { clean($0, asking: .quitsWhenDone) },
            Scene(name: "15e-quit-stopping-homebrew-smallest", destination: .homebrew,
                  width: smallest.width, height: smallest.height) { runHomebrew($0, asking: .stoppingHomebrew) },
            Scene(name: "15f-quit-app-is-held-smallest", destination: .homebrew,
                  width: smallest.width, height: smallest.height, prepare: holdApp),
            Scene(name: "15g-quit-homebrew-outside-a-task-smallest", destination: .history,
                  width: smallest.width, height: smallest.height) { ask(.homebrewWorking, nil, in: $0) },
            Scene(name: "15h-quit-restoring-smallest", destination: .history,
                  width: smallest.width, height: smallest.height) { ask(.restoring, nil, in: $0) },
        ]
    }

    private static func ask(_ step: QuitQuestion.Step, _ host: QuitQuestion.Host?, in store: AppModelStore) {
        store.tasks.askQuit(QuitQuestion(id: UUID(), step: step, host: host, answer: { _ in }))
    }

    private static func clean(_ store: AppModelStore, asking step: QuitQuestion.Step) {
        store.cleanTask.applySnapshotStage(.cleaning)
        ask(step, QuitQuestion.Host(destination: .smartScan, kind: .clean), in: store)
    }

    private static func runHomebrew(_ store: AppModelStore, asking step: QuitQuestion.Step) {
        store.homebrew.applySnapshotOperation(
            .running(label: "Uninstall Casks…"), log: ["==> brew uninstall --cask harbor-vpn"], run: uninstall
        )
        ask(step, brewHost, in: store)
    }

    /// Pare gave up waiting, so the run already shows its Result.
    private static func notStopped(_ store: AppModelStore) {
        store.homebrew.applySnapshotOperation(
            .stopped, log: ["==> brew uninstall --cask harbor-vpn"],
            summary: ["Homebrew has not stopped yet.", "It may still be working."], run: uninstall.ending(uninstall.targets)
        )
        ask(.homebrewNotStopped, brewHost, in: store)
    }

    private static func holdApp(_ store: AppModelStore) {
        store.homebrew.applySnapshotLeave(
            BrewLeaveTask(cask: SnapshotFixtures.brewCasks[1]).started(), state: .running(label: "Leaving Homebrew…"),
            log: ["Restoring app(s) to original locations…"]
        )
        ask(.appIsHeld, QuitQuestion.Host(destination: .homebrew, kind: .leaveHomebrew), in: store)
    }

    private static var uninstall: BrewTaskRun {
        let targets = SnapshotFixtures.brewUninstallBatch.map { BrewTarget(token: $0.token, isFormula: false) }
        return BrewTaskRun(kind: .uninstall, runningTitle: "Uninstalling \(targets.count) apps", targets: targets)
            .starting([targets[0]])
    }

    private static func largestText(_ store: AppModelStore) -> AnyView {
        let scale = DisplayScale(sizeClass: .compact, baseFactor: DisplayScale.compactBase, userZoom: TextZoomController.maxFactor)
        return AnyView(MainShellView(selection: .constant(.homebrew), models: store).environment(\.pareDisplayScale, scale))
    }
}
#endif
