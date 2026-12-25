#if DEBUG
import PareCore
import SwiftUI

/// Progress and Result of a Homebrew batch on the task screen, with canned runs; `10h`, `10i`, `10n` to `10r`; an upgrade's are `10g`.
extension SnapshotRenderer {
    private typealias Pending = HomebrewManagerViewModel.PendingConfirmation

    static var homebrewRunScenes: [Scene] {
        let log = ["==> brew uninstall --cask vlc", "==> Uninstalling Cask vlc", "==> Purging files for version 3.0.23 of Cask vlc"]
        return [
            run("10n-homebrew-run-progress", height: AppTheme.Window.minHeight) { model in
                let run = batchRun.starting([batchTargets[2]])
                model.applySnapshotOperation(.running(label: "Uninstall Casks…"), log: log + skipLog, run: run)
            },
            run("10o-homebrew-run-done") { model in
                let run = uninstallRun([SnapshotFixtures.brewCasks[1]], removed: ["vlc"], wasStopped: false)
                model.applySnapshotOperation(.succeeded, log: log, summary: run.report?.lines ?? [], run: run)
            },
            run("10q-homebrew-run-stopped") { model in
                let base = batchRun.starting([batchTargets[2]]).ending([batchTargets[2]])
                let run = uninstallRun(SnapshotFixtures.brewUninstallBatch, removed: ["vlc"], wasStopped: true, base: base)
                model.applySnapshotOperation(
                    .stopped, log: log + skipLog, summary: (run.report?.lines ?? []) + ["Quit Harbor VPN first."], run: run
                )
            },
            run("10h-homebrew-uninstall-open-apps", height: AppTheme.Window.minHeight) { model in
                let casks = openCasks
                model.requestConfirmation(action: .uninstallCasks, steps: casks.map(BrewBulkPlanning.uninstallStep(for:)), casks: casks)
                model.pendingConfirmation = model.pendingConfirmation?.looking(at: openApps)
            },
            run("10i-homebrew-run-app-open", height: AppTheme.Window.minHeight) { model in
                let casks = openCasks
                let targets = casks.map { BrewTarget(token: $0.token, isFormula: false) }
                let held = BrewTaskRun(Pending(action: .uninstallCasks, steps: casks.map(BrewBulkPlanning.uninstallStep(for:)), casks: casks))?
                    .keeping([targets[0]], reason: BrewRunText.isOpen("Audacity")).ending(targets)
                let run = uninstallRun(casks, removed: ["harbor-vpn"], wasStopped: false, base: held)
                model.applySnapshotOperation(
                    .partiallySucceeded, log: ["Skipped audacity: \(BrewRunText.isOpen("Audacity"))"],
                    summary: (run.report?.lines ?? []) + ["Quit Audacity first."], run: run
                )
            },
            run("10r-homebrew-run-not-stopped") { model in
                let run = uninstallRun([SnapshotFixtures.brewCasks[1]], removed: nil, wasStopped: true)
                model.applySnapshotOperation(
                    .stopped, log: log, summary: ["Homebrew has not stopped yet.", "It may still be working."], run: run
                )
            },
        ]
    }

    private static let skipLog = ["Skipped harbor-vpn: Harbor VPN is open."]

    /// One Homebrew does not quit, one it does.
    private static var openCasks: [BrewCask] { [SnapshotFixtures.brewCasks[2], SnapshotFixtures.brewUninstallBatch[1]] }

    private static var openApps: [RunningApp] {
        zip(openCasks, ["org.audacityteam.audacity", "com.northwind.harbor"]).compactMap { cask, id in
            cask.installedAppPaths.first.map { RunningApp(bundleIdentifier: id, name: cask.token, bundleURL: URL(fileURLWithPath: $0)) }
        }
    }

    private static func run(
        _ name: String, height: CGFloat = 800, prepare: @escaping @MainActor (HomebrewManagerViewModel) -> Void
    ) -> Scene {
        Scene(name: name, destination: .homebrew, width: AppTheme.Window.minWidth, height: height) { prepare($0.homebrew) }
    }

    private static var batchTargets: [BrewTarget] {
        SnapshotFixtures.brewUninstallBatch.map { BrewTarget(token: $0.token, isFormula: false) }
    }

    /// One command ended, one cask kept because its app is open, two not started.
    private static var batchRun: BrewTaskRun {
        let casks = SnapshotFixtures.brewUninstallBatch
        let pending = Pending(action: .uninstallCasks, steps: casks.map(BrewBulkPlanning.uninstallStep(for:)), casks: casks)
        let targets = batchTargets
        return (BrewTaskRun(pending) ?? BrewTaskRun(kind: .uninstall, runningTitle: "", targets: targets))
            .starting([targets[0]]).ending([targets[0]])
            .keeping([targets[1]], reason: BrewRunText.isOpen("Harbor VPN")).ending([targets[1]])
    }

    /// `removed` nil means Homebrew never stopped, so there is no report.
    private static func uninstallRun(
        _ casks: [BrewCask], removed: Set<String>?, wasStopped: Bool, base: BrewTaskRun? = nil
    ) -> BrewTaskRun {
        let pending = Pending(action: .uninstallCasks, steps: casks.map(BrewBulkPlanning.uninstallStep(for:)), casks: casks)
        let targets = pending.targets
        let run = base ?? (BrewTaskRun(pending) ?? BrewTaskRun(kind: .uninstall, runningTitle: "", targets: targets))
            .starting(targets).ending(targets)
        guard let removed else { return run }
        return run.reporting(BrewBatchReport(
            kind: .uninstall, targets: targets, exitedCleanly: [], outdatedBefore: [], casksBefore: casks,
            after: BrewState(formulae: [], casks: casks.filter { !removed.contains($0.token) }, outdated: []),
            wasStopped: wasStopped
        ))
    }
}
#endif
