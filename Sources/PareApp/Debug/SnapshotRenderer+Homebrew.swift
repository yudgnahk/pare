#if DEBUG
import PareCore
import SwiftUI

/// The Homebrew tabs and the uninstall Reviews with canned data.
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
        ] + updateScenes + homebrewRunScenes + homebrewAdoptScenes + homebrewLeaveScenes + homebrewCleanupScenes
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

    /// A batch with two rows open: one whose steps Pare can't read, one whose app is gone.
    private static func openBatch(_ store: AppModelStore) -> AnyView {
        AnyView(MainShellView(selection: .constant(.homebrew), models: store, snapshotRoute: { _ in
            AnyView(BrewTaskScreen(
                viewModel: store.homebrew, tasks: store.tasks, initiallyOpen: ["harbor-vpn", "dbeaver-community"]
            ))
        }))
    }
}
#endif
