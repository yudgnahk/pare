#if DEBUG
import PareCore
import SwiftUI

/// The adopt Review and its Result on the task screen, with canned verdicts; `10s` to `10v`.
extension SnapshotRenderer {
    private typealias Pending = HomebrewManagerViewModel.PendingConfirmation

    static var homebrewAdoptScenes: [Scene] {
        [
            adopt("10s-homebrew-adopt-checking") { $0.pendingConfirmation = Pending(adopting: SnapshotFixtures.brewCandidates) },
            adopt("10t-homebrew-adopt-review") { $0.pendingConfirmation = checked(SnapshotFixtures.brewVerdicts) },
            adopt("10u-homebrew-adopt-nothing") { model in
                let tokens = SnapshotFixtures.brewCandidates.map(\.caskToken)
                model.pendingConfirmation = checked(Dictionary(uniqueKeysWithValues: tokens.map { ($0, .oldHomebrew) }))
            },
            adopt("10v-homebrew-adopt-done") { model in
                let run = adoptedRun
                model.applySnapshotOperation(.succeeded, log: adoptLog, summary: run.report?.lines ?? [], run: run)
            },
        ]
    }

    private static let adoptLog = ["==> brew install --cask --adopt inkscape", "==> Adopting existing App at '/Applications/Inkscape.app'"]

    private static func adopt(_ name: String, prepare: @escaping @MainActor (HomebrewManagerViewModel) -> Void) -> Scene {
        Scene(name: name, destination: .homebrew, width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight) { store in
            store.homebrew.selectedTab = .migrate
            prepare(store.homebrew)
        }
    }

    /// Set directly: a request would ask the canned Homebrew, which answers nothing.
    private static func checked(_ verdicts: [String: AdoptVerdict]) -> Pending {
        var pending = Pending(adopting: SnapshotFixtures.brewCandidates)
        pending.resolve(verdicts)
        return pending
    }

    /// Every app Homebrew could take over is a cask afterwards.
    private static var adoptedRun: BrewTaskRun {
        let pending = checked(SnapshotFixtures.brewVerdicts)
        let targets = pending.targets
        let adopted = targets.map {
            BrewCask(token: $0.token, version: "1.0", autoUpdates: false, installedAppNames: ["\($0.name).app"], installDate: nil)
        }
        let run = BrewTaskRun(pending) ?? BrewTaskRun(kind: .adopt, runningTitle: "", targets: targets)
        return run.starting(targets).ending(targets).reporting(BrewBatchReport(
            kind: .adopt, targets: targets, exitedCleanly: [], outdatedBefore: [],
            after: BrewState(formulae: [], casks: adopted, outdated: []), wasStopped: false
        ))
    }
}
#endif
