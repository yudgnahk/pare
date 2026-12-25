#if DEBUG
import PareCore
import SwiftUI

/// The update screen for Homebrew upgrades with canned lists and runs; every name starts with `10g`.
extension SnapshotRenderer {
    static var updateScenes: [Scene] {
        [
            update("10g-updates-review", commandsOpen: true) { $0.homebrew.requestUpgradeAll() },
            update("10ga-updates-review-one") { store in
                store.homebrew.upgrade(package: SnapshotFixtures.brewOutdated[3])
            },
            update("10gb-updates-progress") { store in
                let run = upgradeRun(["cmake", "wget"], casks: ["audacity"])
                let formulae = Array(run.targets.prefix(2))
                store.homebrew.applySnapshotOperation(
                    .running(label: "Upgrade Packages…"), log: progressLog,
                    run: run.starting(formulae).hinting(formulae[0]).hinting(formulae[1])
                )
            },
            update("10gc-updates-result-partial", height: 800) { store in
                let run = repairRun
                store.homebrew.applySnapshotOperation(
                    .partiallySucceeded, log: sudoLog, summary: run.report?.lines ?? [],
                    passwordCommands: ["brew upgrade --cask audacity"], repairs: run.report?.repairs ?? [], run: run,
                    passwordTargets: [BrewTarget(token: "audacity", isFormula: false)]
                )
            },
            update("10gd-updates-result-done") { store in
                let run = doneRun
                store.homebrew.applySnapshotOperation(.succeeded, log: progressLog, summary: run.report?.lines ?? [], run: run)
            },
        ]
    }

    private static let progressLog = [
        "==> brew upgrade --formula cmake wget", "==> Upgrading 2 outdated packages:", "cmake 4.1.0 -> 4.2.1, wget 1.25.0 -> 1.26.0",
        "==> Upgrading cmake", "==> Pouring cmake--4.2.1.arm64_tahoe.bottle.tar.gz", "==> Upgrading wget",
    ]
    private static let sudoLog = [
        "==> brew upgrade --cask vlc audacity", "sudo: a terminal is required to read the password",
        "sudo: a password is required", "Failed: brew exited with code 1",
    ]

    private static func update(
        _ name: String, height: CGFloat = AppTheme.Window.minHeight, commandsOpen: Bool = false,
        prepare: @escaping @MainActor (AppModelStore) -> Void
    ) -> Scene {
        Scene(
            name: name, destination: .homebrew, width: AppTheme.Window.minWidth, height: height,
            sheet: { store in
                AnyView(MainShellView(selection: .constant(.homebrew), models: store, snapshotRoute: { _ in
                    AnyView(UpdateTaskScreen(
                        model: store.updates, homebrew: store.homebrew, tasks: store.tasks, startsWithCommandsOpen: commandsOpen
                    ))
                }))
            }
        ) { store in
            store.homebrew.selectedTab = .outdated
            prepare(store)
        }
    }

    private static func upgradeRun(_ formulae: [String], casks: [String]) -> BrewTaskRun {
        let targets = formulae.map { BrewTarget(token: $0, isFormula: true) } + casks.map { BrewTarget(token: $0, isFormula: false) }
        return BrewTaskRun(kind: .upgrade, runningTitle: "Upgrading \(targets.count) packages", targets: targets)
    }

    /// Every extra of a Result: a related package, an unfinished upgrade to repair, a password command, one failure to try again.
    private static var repairRun: BrewTaskRun {
        let run = upgradeRun(["cmake", "wget"], casks: ["vlc", "audacity"])
        let before = SnapshotFixtures.brewOutdated.filter { !$0.pinned }
        let casks = [("vlc", "3.0.23.upgrading"), ("audacity", "3.7.5"), ("firefox", "162.0.2")].map {
            BrewCask(token: $0.0, version: $0.1, autoUpdates: false, installedAppNames: [], installDate: nil)
        }
        let report = BrewBatchReport(
            kind: .upgrade, targets: run.targets, exitedCleanly: [], outdatedBefore: before, casksBefore: SnapshotFixtures.brewCasks,
            after: BrewState(formulae: [], casks: casks, outdated: before.filter { ["audacity", "wget"].contains($0.name) }),
            wasStopped: false
        )
        return run.starting(run.targets).ending(run.targets).reporting(report)
    }

    private static var doneRun: BrewTaskRun {
        let run = upgradeRun(["cmake", "wget"], casks: ["audacity"])
        let report = BrewBatchReport(
            kind: .upgrade, targets: run.targets, exitedCleanly: [], outdatedBefore: SnapshotFixtures.brewOutdated,
            after: BrewState(
                formulae: [],
                casks: [BrewCask(token: "audacity", version: "3.8.0", autoUpdates: false, installedAppNames: [], installDate: nil)],
                outdated: SnapshotFixtures.brewOutdated.filter { ["nginx", "firefox", "vlc"].contains($0.name) }
            ),
            wasStopped: false
        )
        return run.starting(run.targets).ending(run.targets).reporting(report)
    }
}
#endif
