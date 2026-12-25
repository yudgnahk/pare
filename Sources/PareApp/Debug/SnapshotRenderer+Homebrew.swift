#if DEBUG
import PareCore
import SwiftUI

/// The Homebrew tabs and sheets with canned data.
extension SnapshotRenderer {
    static var homebrewScenes: [Scene] {
        [
            tab("10-homebrew-formulae", .formulae) { _ in },
            tab("10a-homebrew-casks-selected", .casks) { $0.toggleSelection(id: "vlc") },
            tab("10b-homebrew-outdated", .outdated) { _ in },
            tab("10c-homebrew-adopt", .migrate) { _ in },
            tab("10d-homebrew-updating", .outdated) { $0.applySnapshotUpdating(line: "Updating Homebrew...") },
            tab("10e-homebrew-old-list", .outdated, width: AppTheme.Window.minWidth) {
                $0.reloadError = "Could not update Homebrew. " + HomebrewManagerViewModel.oldListText(date: $0.listDate)
            },
            Scene(
                name: "10f-homebrew-uninstall-cask", destination: .homebrew,
                width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight
            ) { store in
                store.homebrew.uninstall(cask: SnapshotFixtures.brewCasks[1])
            },
            Scene(name: "10g-homebrew-upgrade-sheets", destination: .homebrew, width: 1100, height: 460, sheet: upgradeSheets) { _ in },
            Scene(name: "10h-homebrew-adopt-sheets", destination: .homebrew, width: 1640, height: 600, sheet: adoptSheets) { _ in },
            Scene(name: "10i-homebrew-operation-sheets", destination: .homebrew, width: 1300, height: 1500, sheet: operationSheets) { _ in },
            Scene(name: "10j-homebrew-leave-sheets", destination: .homebrew, width: 1000, height: 320, sheet: leaveSheets) { _ in },
            Scene(name: "10k-homebrew-uninstall-casks", destination: .homebrew, height: 900, sheet: openBatch) { store in
                let casks = SnapshotFixtures.brewUninstallBatch
                store.homebrew.requestConfirmation(
                    action: .uninstallCasks, steps: casks.map(BrewBulkPlanning.uninstallStep(for:)), casks: casks
                )
            },
            tab("10l-homebrew-uninstall-formulae", .formulae, width: AppTheme.Window.minWidth) { model in
                ["imagemagick", "pandoc", "wget"].forEach(model.toggleSelection(id:))
                model.requestBulkAction()
            },
            tab("10m-homebrew-remove-record", .casks, width: AppTheme.Window.minWidth) { model in
                model.casks.first(where: \.removesLoginItems).map(model.uninstall(cask:))
            },
        ] + homebrewRunScenes
    }

    private static func tab(
        _ name: String, _ tab: HomebrewManagerViewModel.Tab, width: CGFloat = 1240,
        prepare: @escaping @MainActor (HomebrewManagerViewModel) -> Void
    ) -> Scene {
        Scene(name: name, destination: .homebrew, width: width) { store in
            store.homebrew.selectedTab = tab
            prepare(store.homebrew)
        }
    }

    /// The sheet each request opens, side by side.
    private static func confirmations(_ requests: [@MainActor (HomebrewManagerViewModel) -> Void]) -> AnyView {
        AnyView(HStack(alignment: .top, spacing: 12) {
            ForEach(requests.indices, id: \.self) { index in
                if let pending = pending(after: requests[index]) {
                    HomebrewConfirmationSheet(pending: pending, onCancel: {}, onConfirm: {})
                }
            }
        }.padding(12))
    }

    private static func pending(after request: @MainActor (HomebrewManagerViewModel) -> Void) -> HomebrewManagerViewModel.PendingConfirmation? {
        let model = SnapshotFixtures.makeHomebrewModel()
        request(model)
        return model.pendingConfirmation
    }

    /// A batch with two rows open: one whose steps Pare can't read, one whose app is gone.
    private static func openBatch(_ store: AppModelStore) -> AnyView {
        AnyView(MainShellView(selection: .constant(.homebrew), models: store, snapshotRoute: { _ in
            AnyView(BrewTaskScreen(
                viewModel: store.homebrew, tasks: store.tasks, initiallyOpen: ["harbor-vpn", "dbeaver-community"]
            ))
        }))
    }

    private static func upgradeSheets(_: AppModelStore) -> AnyView {
        confirmations([{ $0.requestUpgradeAll() }, { $0.requestUpgradeSelfUpdating() }])
    }

    private static func adoptSheets(_: AppModelStore) -> AnyView {
        let checking = HomebrewManagerViewModel.PendingConfirmation(adopting: Array(SnapshotFixtures.brewCandidates.prefix(2)))
        var checked = HomebrewManagerViewModel.PendingConfirmation(adopting: SnapshotFixtures.brewCandidates)
        checked.resolve(SnapshotFixtures.brewVerdicts)
        var refused = checking
        refused.resolve(Dictionary(uniqueKeysWithValues: checking.candidates.map { ($0.caskToken, .oldHomebrew) }))
        return AnyView(HStack(alignment: .top, spacing: 12) {
            HomebrewConfirmationSheet(pending: checking, onCancel: {}, onConfirm: {})
            HomebrewConfirmationSheet(pending: checked, onCancel: {}, onConfirm: {})
            HomebrewConfirmationSheet(pending: refused, onCancel: {}, onConfirm: {})
        }.padding(12))
    }

    private static func leaveSheets(_: AppModelStore) -> AnyView {
        let casks = SnapshotFixtures.brewCasks
        return AnyView(HStack(alignment: .top, spacing: 12) {
            ForEach([casks[1], casks.first(where: \.removesLaunchItems)].compactMap { $0 }) { cask in
                LeaveHomebrewConfirmSheet(cask: cask, quitsApp: .constant(false), onCancel: {}, onConfirm: {})
            }
        }.padding(12))
    }

    private static func operationSheets(_: AppModelStore) -> AnyView {
        let log = ["==> brew upgrade --cask audacity", "==> Downloading https://example.com/audacity.dmg"]
        let sudo = ["sudo: a terminal is required to read the password", "sudo: a password is required", "Failed: brew exited with code 1"]
        return AnyView(VStack(spacing: 12) {
            HStack(spacing: 12) {
                operation(.running(label: "Upgrade Packages…"), log: log)
                operation(.succeeded, log: log, summary: ["Upgraded 3.", "Also upgraded: pandoc."])
            }
            HStack(spacing: 12) {
                operation(.stopped, log: log, summary: stopped.lines, repairs: stopped.repairs)
                operation(
                    .partiallySucceeded, log: log + sudo, summary: ["Upgraded 2 of 3.", "Not upgraded: audacity."],
                    passwordCommands: ["brew upgrade --cask audacity"]
                )
            }
            operation(.failed(untouched[0]), log: log, summary: untouched)
        }.padding(12))
    }

    /// Homebrew calls the cask current, and its app did not change.
    private static var untouched: [String] {
        BrewBatchReport(
            kind: .upgrade, targets: [BrewTarget(token: "audacity", isFormula: false)], exitedCleanly: [], outdatedBefore: [],
            appChanges: ["audacity": .untouched],
            after: BrewState(formulae: [], casks: [BrewCask(
                token: "audacity", version: "3.8.0", autoUpdates: true, installedAppNames: [], installDate: nil
            )], outdated: []),
            wasStopped: false
        ).lines
    }

    /// One lost app, one unfinished upgrade and one app that was gone before; no canned app path exists.
    private static var stopped: BrewBatchReport {
        let unfinished = BrewCask(token: "vlc", version: "3.0.23.upgrading", autoUpdates: false, installedAppNames: [], installDate: nil)
        return BrewBatchReport(
            kind: .upgrade, targets: ["audacity", "vlc", "keka"].map { BrewTarget(token: $0, isFormula: false) }, exitedCleanly: [],
            outdatedBefore: [], casksBefore: SnapshotFixtures.brewCasks,
            after: BrewState(
                formulae: [], casks: SnapshotFixtures.brewCasks.filter { $0.token != "vlc" } + [unfinished], outdated: []
            ),
            wasStopped: true
        )
    }

    private static func operation(
        _ state: HomebrewManagerViewModel.OperationState, log: [String], summary: [String] = [], passwordCommands: [String] = [],
        repairs: [CaskRepair] = []
    ) -> some View {
        let model = SnapshotFixtures.makeHomebrewModel()
        model.applySnapshotOperation(state, log: log, summary: summary, passwordCommands: passwordCommands, repairs: repairs)
        return BrewOperationSheet(viewModel: model)
    }
}
#endif
