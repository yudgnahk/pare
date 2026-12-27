#if DEBUG
import PareCore
import SwiftUI

/// The update screen with canned lists and runs, from Homebrew's tab and from Apps; every name starts with `10g`.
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
        ] + passwordScenes + appUpdateScenes
    }

    /// Casks only Terminal can upgrade: beside others, alone, and a Result with every ending of a cask.
    private static var passwordScenes: [Scene] {
        [
            update("10gh-updates-review-password", height: 800, commandsOpen: true) { store in
                store.homebrew.outdated = SnapshotFixtures.brewOutdated + SnapshotFixtures.brewPasswordCasks
                store.homebrew.requestUpgradeAll()
            },
            update("10gi-updates-review-password-only") { store in
                store.homebrew.outdated = SnapshotFixtures.brewPasswordCasks
                store.homebrew.requestUpgradeAll()
            },
            update("10gj-updates-result-reasons", height: 800) { store in
                let run = reasonsRun
                store.homebrew.applySnapshotOperation(
                    .partiallySucceeded, log: reasonsLog, summary: run.report?.lines ?? [],
                    passwordCommands: ["brew upgrade --cask audacity", "brew upgrade --cask harbor-vpn"], run: run,
                    passwordTargets: Set(run.held + [BrewTarget(token: "audacity", isFormula: false)])
                )
            },
        ]
    }

    /// Asked for in Apps: both groups, only hand-overs with each row state, and a Result with what is left to do.
    private static var appUpdateScenes: [Scene] {
        [
            update("10ge-updates-apps-review", destination: .apps) { store in
                _ = openAppUpdates(SnapshotFixtures.updateApps, in: store)
            },
            update("10gf-updates-apps-handoffs", destination: .apps) { store in
                let apps = SnapshotFixtures.updateApps.filter { $0.name != "Tidepool" && $0.name != "Quillfeather" }
                let plan = openAppUpdates(apps, in: store)
                let ids = Dictionary(plan.items.map { ($0.name, $0.id) }) { first, _ in first }
                store.updates.applySnapshotHandoffs(
                    UpdateHandoffState()
                        .saying(UpdateHandoffText.opened("Brasswork"), for: ids["Brasswork"] ?? "")
                        .marking(updated: [ids["Harbor Mail"] ?? ""])
                )
            },
            update("10gg-updates-apps-result", destination: .apps) { store in
                let plan = openAppUpdates(SnapshotFixtures.updateApps, in: store)
                guard let review = store.updates.review else { return }
                store.updates.leaveTask()
                let target = BrewTarget(token: "tidepool", isFormula: false)
                let run = BrewTaskRun(
                    kind: .upgrade, runningTitle: "Updating Tidepool", targets: [target], names: [target: "Tidepool"],
                    destination: .apps
                )
                let report = BrewBatchReport(
                    kind: .upgrade, targets: [target], exitedCleanly: [], outdatedBefore: SnapshotFixtures.updateBrewState.outdated,
                    after: BrewState(
                        formulae: [],
                        casks: [BrewCask(token: "tidepool", version: "2.2", autoUpdates: false, installedAppNames: [], installDate: nil)],
                        outdated: SnapshotFixtures.updateBrewState.outdated.filter { $0.name != "tidepool" }
                    ),
                    wasStopped: false
                )
                let done = run.starting([target]).ending([target]).reporting(report)
                store.homebrew.applySnapshotOperation(.succeeded, log: progressLog, summary: done.report?.lines ?? [], run: done)
                let harbor = plan.items.first { $0.name == "Harbor Mail" }?.id ?? ""
                store.updates.applySnapshotHandoffs(
                    UpdateHandoffState().saying(UpdateHandoffText.openedStore(for: "Harbor Mail"), for: harbor), confirmed: review
                )
            },
        ]
    }

    /// The same way the Apps tab opens the screen, on canned answers.
    private static func openAppUpdates(_ apps: [InstalledApp], in store: AppModelStore) -> UpdatePlan {
        let state = SnapshotFixtures.updateBrewState
        let plan = UpdatePlanner(homebrew: .read(state, listDay: "24 Dec 2026 at 09:12")).plan(apps: apps)
        _ = store.homebrew.openUpdates(plan, state: state, tickingSelfUpdating: false)
        return plan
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
        _ name: String, destination: AppDestination = .homebrew, height: CGFloat = AppTheme.Window.minHeight,
        commandsOpen: Bool = false,
        prepare: @escaping @MainActor (AppModelStore) -> Void
    ) -> Scene {
        Scene(
            name: name, destination: destination, width: AppTheme.Window.minWidth, height: height,
            root: { store in
                AnyView(MainShellView(selection: .constant(destination), models: store, snapshotRoute: { _ in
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

    /// Upgraded, stopped at the password, not downloaded, and one the Review held back.
    private static var reasonsRun: BrewTaskRun {
        var run = upgradeRun([], casks: ["vlc", "audacity", "firefox"])
        run.held = [BrewTarget(token: "harbor-vpn", isFormula: false)]
        let before = SnapshotFixtures.brewOutdated.filter { !$0.isFormula }
        let casks = ["vlc", "audacity", "firefox"].map {
            BrewCask(token: $0, version: "1.0", autoUpdates: false, installedAppNames: [], installDate: nil)
        }
        let report = BrewBatchReport(
            kind: .upgrade, targets: run.targets, exitedCleanly: [], outdatedBefore: before,
            after: BrewState(formulae: [], casks: casks, outdated: before.filter { $0.name != "vlc" }), wasStopped: false
        )
        let step = BrewStep(arguments: ["upgrade", "--cask"], targets: run.targets)
        return run.starting(run.targets).ending(run.targets)
            .failing(BrewFailureLog.reasons(in: reasonsLog, for: step)).reporting(report, needsPassword: true)
    }

    private static let reasonsLog = [
        "==> brew upgrade --cask vlc audacity firefox", "==> Upgrading 3 outdated packages:", "==> Upgrading vlc", "==> Upgrading audacity",
        "sudo: a terminal is required to read the password; either use ssh's -t option or configure an askpass helper",
        "Error: audacity: Failure while executing; `/usr/bin/sudo -u root -E -- /usr/sbin/installer -pkg Audacity.pkg -target /` exited with 1."
            + " Here's the output:",
        "sudo: a terminal is required to read the password; either use ssh's -t option or configure an askpass helper",
        "Error: firefox: Download failed for firefox.", "Failed: brew exited with code 1",
    ]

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
