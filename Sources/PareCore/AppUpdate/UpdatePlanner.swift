import Foundation

/// Decides who updates each app from what was already read; it reads nothing and runs nothing.
public struct UpdatePlanner: Sendable {
    public enum Homebrew: Sendable {
        /// No Homebrew on this Mac: every app keeps its own route.
        case absent
        case unreadable
        /// `listDay` is when Homebrew's list was last refreshed, formatted for a sentence.
        case read(BrewState, listDay: String?)
    }

    private let homebrew: Homebrew

    public init(homebrew: Homebrew) {
        self.homebrew = homebrew
    }

    /// One row per app with a newer version that was read; an app without one gets no row.
    public func plan(apps: [InstalledApp]) -> UpdatePlan {
        UpdatePlan(items: apps.compactMap(item(for:)))
    }

    /// Rows for Homebrew's own Outdated list. Pinned packages are left out; `apps` only gives a cask its app.
    public func plan(packages: [BrewOutdatedPackage], apps: [InstalledApp] = []) -> UpdatePlan {
        UpdatePlan(items: BrewBulkPlanning.upgradeablePackages(from: packages).map { package in
            UpdatePlanItem(package: package, app: app(of: package, among: apps))
        })
    }

    // MARK: - One app

    private enum HomebrewVerdict {
        /// No cask put this app here, as far as Pare can tell.
        case notHomebrews
        case noRow
        case upgrade(BrewOutdatedPackage)
        case refused(UpdateRefusal, BrewOutdatedPackage?)
    }

    private func item(for app: InstalledApp) -> UpdatePlanItem? {
        let own = app.updateInfo.flatMap { $0.hasUpdate ? $0 : nil }
        switch verdict(for: app, hasOwnAnswer: own != nil) {
        case .noRow:
            return nil
        case .upgrade(let package):
            return UpdatePlanItem(app: app, package: package, route: .homebrew(package))
        case .refused(let refusal, let package):
            if let own { return UpdatePlanItem(app: app, own: own, route: .ownUpdater(refusal)) }
            return package.map { UpdatePlanItem(app: app, package: $0, route: .ownUpdater(refusal)) }
        case .notHomebrews:
            return own.map { UpdatePlanItem(app: app, own: $0, route: Self.ownRoute(for: $0)) }
        }
    }

    private static func ownRoute(for own: UpdateInfo) -> UpdateRoute {
        own.channel == .mas ? .appStore(own.updateURL) : .ownUpdater(.ownUpdaterIsSafer)
    }

    private func verdict(for app: InstalledApp, hasOwnAnswer: Bool) -> HomebrewVerdict {
        guard app.isHomebrewManaged else { return .notHomebrews }
        switch homebrew {
        case .absent:
            return .notHomebrews
        case .unreadable:
            return hasOwnAnswer ? .refused(.homebrewUnreadable, nil) : .noRow
        case .read(let state, let listDay):
            guard let cask = Self.cask(of: app, in: state.casks) else { return .notHomebrews }
            guard let package = state.outdated.first(where: { !$0.isFormula && $0.name == cask.token }) else {
                return hasOwnAnswer ? .refused(.homebrewHasNoNewerVersion(of: app.name, listDay: listDay), nil) : .noRow
            }
            guard !package.pinned else { return .refused(.pinnedInHomebrew(app.name), package) }
            // Homebrew's list goes stale when a cask updates itself, so its word alone is not a newer version.
            guard hasOwnAnswer || !package.isAutoUpdate else { return .noRow }
            return .upgrade(package)
        }
    }

    // MARK: - Casks and apps

    /// The cask that put an app at this exact path, else one that names no path but carries the app's name.
    static func cask(of app: InstalledApp, in casks: [BrewCask]) -> BrewCask? {
        let path = app.path.lowercased()
        if let exact = casks.first(where: { $0.installedAppPaths.contains { $0.lowercased() == path } }) { return exact }
        let token = HomebrewCaskroom.token(forAppName: app.name, path: app.path, installedTokens: Set(casks.map(\.token)))
        return casks.first { $0.token == token && $0.installedAppPaths.isEmpty }
    }

    /// Only an app at a path the cask names; a name alone is not enough to show an app beside a package.
    private func app(of package: BrewOutdatedPackage, among apps: [InstalledApp]) -> InstalledApp? {
        guard !package.isFormula, case .read(let state, _) = homebrew,
              let cask = state.casks.first(where: { $0.token == package.name }) else { return nil }
        let paths = Set(cask.installedAppPaths.map { $0.lowercased() })
        return apps.first { paths.contains($0.path.lowercased()) }
    }
}
