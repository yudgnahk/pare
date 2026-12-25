import Foundation
import PareCore

enum AppUpdateAnswer {
    /// Who updates each app; `state` is what Homebrew said just now, nil when it was not asked or did not answer.
    case plan(UpdatePlan, state: BrewState?)
    /// Homebrew can't be asked now; one short sentence on why.
    case unavailable(String)
    /// A Review, a run or its Result holds the update screen or the Homebrew tab; the shell has said so.
    case reviewWaiting
}

// MARK: - Update and Update All in Apps

extension HomebrewManagerViewModel {
    /// Reads Homebrew once for all the apps, and only when one of them is Homebrew's: an app's feed can be ahead of its list.
    func planUpdates(of apps: [InstalledApp]) async -> AppUpdateAnswer {
        guard !refusesWhileTaskShows() else { return .reviewWaiting }
        guard apps.contains(where: \.isHomebrewManaged) else {
            return .plan(UpdatePlanner(homebrew: .absent).plan(apps: apps), state: nil)
        }
        guard !isBusy else { return .unavailable(Self.busyText) }
        guard let state = try? await BrewState.read(runner: runner, showAllFormulae: showAllFormulae) else {
            return .plan(UpdatePlanner(homebrew: .unreadable).plan(apps: apps), state: nil)
        }
        // Pare does not refresh the list here, so a row can say how old the list is.
        let listDay = updater.lastUpdated().map(AppDateFormat.inlineDayAndTime)
        return .plan(UpdatePlanner(homebrew: .read(state, listDay: listDay)).plan(apps: apps), state: state)
    }

    /// Opens the update screen over Apps; false when Homebrew got busy or the plan has no row.
    func openUpdates(_ plan: UpdatePlan, state: BrewState?, tickingSelfUpdating: Bool) -> Bool {
        let runs = plan.homebrewItems
        guard shownTask == nil, runs.isEmpty || !isBusy else { return false }
        state.map(apply)
        return onUpgradeRequest(UpgradeRequest(
            destination: .apps, plan: plan,
            ticked: Set(runs.filter { tickingSelfUpdating || !$0.updatesItself }.map(\.id)),
            // One app is named alone, as its row's button always did; many are one command, as Upgrade All.
            commands: plan.items.count == 1 ? .perPackage : .perKind,
            appPaths: plan.appPaths(for: Set(runs.map(\.id)))
        ))
    }

    static let busyText = "Homebrew is busy. Try again in a moment."

    private var isBusy: Bool {
        isOperationRunning || isUpdatingList || shownTask != nil
    }
}
