import Foundation
import PareCore

/// An upgrade Homebrew has ready for an app in the Apps tab.
struct AppUpgradeOffer {
    let app: InstalledApp
    let package: BrewOutdatedPackage
    fileprivate let state: BrewState
}

enum AppUpdateAnswer {
    case offer(AppUpgradeOffer)
    /// No cask installed this app.
    case notACask
    /// Homebrew can't update it now; one or two short sentences on why.
    case unavailable(String)
    /// A Review, a run or its Result holds the Homebrew tab; the shell has said so.
    case reviewWaiting
}

// MARK: - The Update button in Apps

extension HomebrewManagerViewModel {
    /// Asks Homebrew before anything runs, because an app's own feed can be ahead of Homebrew's list.
    func answer(forUpdateOf app: InstalledApp) async -> AppUpdateAnswer {
        guard !refusesWhileTaskShows() else { return .reviewWaiting }
        guard !isBusy else { return Self.busyAnswer }
        guard let state = try? await BrewState.read(runner: runner, showAllFormulae: showAllFormulae) else {
            return .unavailable("Pare couldn't ask Homebrew about this app.")
        }
        guard let cask = Self.cask(of: app, in: state.casks) else { return .notACask }
        guard let package = state.outdated.first(where: { !$0.isFormula && $0.name == cask.token }) else {
            return .unavailable(noNewerVersionText(for: app))
        }
        guard !package.pinned else { return .unavailable("\(app.name) is pinned in Homebrew, so it stays as it is.") }
        return .offer(AppUpgradeOffer(app: app, package: package, state: state))
    }

    /// Opens the same Review, log and report as an upgrade in the Homebrew tab, over Apps; false when Homebrew got busy.
    func requestUpgrade(_ offer: AppUpgradeOffer) -> Bool {
        guard !isBusy else { return false }
        apply(offer.state)
        return onUpgradeRequest(UpgradeRequest(
            destination: .apps, plan: updatePlan(for: [offer.package], apps: [offer.app]),
            ticked: [UpdatePlanItem.id(of: offer.package.target)], commands: .perPackage,
            appPaths: [offer.package.name: offer.app.path]
        ))
    }

    static let busyText = "Homebrew is busy. Try again in a moment."
    private static let busyAnswer = AppUpdateAnswer.unavailable(busyText)

    private var isBusy: Bool {
        isOperationRunning || isUpdatingList || shownTask != nil
    }

    /// The cask that put an app at this exact path, else one that names no path but carries the app's name.
    private static func cask(of app: InstalledApp, in casks: [BrewCask]) -> BrewCask? {
        let path = app.path.lowercased()
        if let exact = casks.first(where: { $0.installedAppPaths.contains { $0.lowercased() == path } }) { return exact }
        let token = HomebrewCaskroom.token(forAppName: app.name, path: app.path)
        return casks.first { $0.token == token && $0.installedAppPaths.isEmpty }
    }

    /// Pare does not refresh the list here, so it says how old the list is.
    func noNewerVersionText(for app: InstalledApp) -> String {
        guard let date = updater.lastUpdated() else { return "Homebrew has no newer version of \(app.name) yet." }
        let day = AppDateFormat.inlineDayAndTime(date)
        return "Homebrew has no newer version of \(app.name) yet. Its list is from \(day)."
    }
}
