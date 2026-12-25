import PareCore

// MARK: - Requests that open the confirmation sheet

extension HomebrewManagerViewModel {
    func requestUpgradeAll() {
        requestConfirmation(action: .upgradePackages, steps: BrewBulkPlanning.upgradeSteps(for: upgradeAllPackages))
    }

    func requestUpgradeSelfUpdating() {
        requestConfirmation(action: .upgradePackages, steps: BrewBulkPlanning.upgradeSteps(for: selfUpdatingPackages))
    }

    func upgrade(package: BrewOutdatedPackage) {
        guard !package.pinned else { return }
        requestConfirmation(action: .upgradePackages, steps: [BrewBulkPlanning.upgradeStep(for: package)])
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
            requestConfirmation(action: .upgradePackages, steps: values.map(BrewBulkPlanning.upgradeStep(for:)))
        case .migrate:
            let values = migrationCandidates.filter { selected.contains($0.id) }
            requestAdopt(values)
        }
    }
}
