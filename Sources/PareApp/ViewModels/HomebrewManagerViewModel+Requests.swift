import Foundation
import PareCore

// MARK: - Requests that open a Review

extension HomebrewManagerViewModel {
    /// The casks that update themselves are listed too, unticked.
    func requestUpgradeAll() {
        requestUpgrade(listing: upgradeAllPackages + selfUpdatingPackages, ticking: upgradeAllPackages, commands: .perKind)
    }

    func requestUpgradeSelfUpdating() {
        requestUpgrade(listing: selfUpdatingPackages, ticking: selfUpdatingPackages, commands: .perKind)
    }

    func upgrade(package: BrewOutdatedPackage) {
        guard !package.pinned else { return }
        requestUpgrade(listing: [package], ticking: [package], commands: .perPackage)
    }

    /// Opens the update screen; `ticking` is what the button upgrades when the user changes nothing.
    private func requestUpgrade(
        listing: [BrewOutdatedPackage], ticking: [BrewOutdatedPackage], commands: UpgradeRequest.Commands
    ) {
        guard !ticking.isEmpty, !refusesWhileTaskShows(), !isOperationRunning, !isUpdatingList else { return }
        _ = onUpgradeRequest(UpgradeRequest(
            destination: .homebrew, plan: updatePlan(for: listing),
            ticked: Set(ticking.map { UpdatePlanItem.id(of: $0.target) }), commands: commands,
            iconPaths: Dictionary(casks.compactMap { cask in cask.installedAppPaths.first.map { (cask.token, $0) } }) { first, _ in first }
        ))
    }

    /// Rows for the update screen; `apps` only gives a cask its app.
    func updatePlan(for packages: [BrewOutdatedPackage], apps: [InstalledApp] = []) -> UpdatePlan {
        let state = BrewState(formulae: formulae, casks: casks, outdated: outdated)
        return UpdatePlanner(homebrew: .read(state, listDay: nil)).plan(packages: packages, apps: apps)
    }

    /// Tokens of the casks whose app is open now, by the paths Homebrew or the caller names.
    func openCasks(among tokens: [String], extraPaths: [String: String] = [:]) -> Set<String> {
        let open = Set(runningApps.runningApps().compactMap { $0.bundleURL?.standardizedFileURL.path.lowercased() })
        guard !open.isEmpty else { return [] }
        return Set(tokens.filter { token in
            let named = casks.first { $0.token == token }?.installedAppPaths ?? []
            return (named + [extraPaths[token]].compactMap { $0 }).contains { open.contains($0.lowercased()) }
        })
    }

    func uninstall(formula: BrewFormula) {
        requestConfirmation(action: .uninstallFormulae, steps: [BrewBulkPlanning.uninstallStep(for: formula)])
    }

    func uninstall(cask: BrewCask) {
        requestConfirmation(action: .uninstallCasks, steps: [BrewBulkPlanning.uninstallStep(for: cask)], casks: [cask])
    }

    func migrate(candidate: MigrationCandidate) {
        requestAdopt([candidate])
    }

    func requestBulkAction() {
        let selected = tabSelections[selectedTab]
        switch selectedTab {
        case .formulae:
            let values = formulae.filter { selected.contains($0.id) }
            requestConfirmation(action: .uninstallFormulae, steps: values.map(BrewBulkPlanning.uninstallStep(for:)))
        case .casks:
            let values = casks.filter { selected.contains($0.id) }
            requestConfirmation(action: .uninstallCasks, steps: values.map(BrewBulkPlanning.uninstallStep(for:)), casks: values)
        case .outdated:
            let values = BrewBulkPlanning.upgradeablePackages(from: outdated.filter { selected.contains($0.id) })
            requestUpgrade(listing: values, ticking: values, commands: .perPackage)
        case .migrate:
            let values = migrationCandidates.filter { selected.contains($0.id) }
            requestAdopt(values)
        }
    }
}
