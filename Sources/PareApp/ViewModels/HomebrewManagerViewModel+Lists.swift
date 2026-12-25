import Foundation
import PareCore

// MARK: - What the lists show

extension HomebrewManagerViewModel {
    /// Exactly what Upgrade All counts and upgrades.
    var upgradeAllPackages: [BrewOutdatedPackage] {
        BrewBulkPlanning.upgradeablePackages(from: BrewListFiltering.brewManagedOutdated(outdated))
    }

    /// Exactly what the self-updating section's button counts and upgrades.
    var selfUpdatingPackages: [BrewOutdatedPackage] {
        BrewBulkPlanning.upgradeablePackages(from: BrewListFiltering.autoUpdateOutdated(outdated))
    }

    var filteredFormulae: [BrewFormula] {
        BrewListFiltering.filterFormulae(
            formulae,
            search: searchText,
            sortField: formulaSortField,
            ascending: formulaSortAscending
        )
    }

    func toggleFormulaSort(_ field: FormulaSortField) {
        if formulaSortField == field {
            formulaSortAscending.toggle()
        } else {
            formulaSortField = field
            formulaSortAscending = field == .name
        }
    }

    var filteredCasks: [BrewCask] {
        BrewListFiltering.filterCasks(casks, search: searchText)
    }

    var filteredOutdated: [BrewOutdatedPackage] {
        BrewListFiltering.filterOutdated(outdated, search: searchText)
    }

    var filteredMigrationCandidates: [MigrationCandidate] {
        BrewListFiltering.filterMigrationCandidates(migrationCandidates, search: searchText)
    }

    var selectedCount: Int {
        tabSelections.count(in: selectedTab)
    }

    /// Count of selected items that can actually run the current tab's bulk action.
    /// On Outdated, pinned packages are excluded (they cannot be upgraded).
    var actionableSelectedCount: Int {
        guard selectedTab == .outdated else { return selectedCount }
        let selected = tabSelections[.outdated]
        return outdated.filter { selected.contains($0.id) && !$0.pinned }.count
    }

    static func oldListText(date: Date?) -> String {
        guard let date else { return "Showing the old list." }
        return "Showing the list from \(AppDateFormat.inlineDayAndTime(date))."
    }

    var listDateText: String? {
        listDate.map { "List updated \(AppDateFormat.inlineDayAndTime($0))" }
    }
}
