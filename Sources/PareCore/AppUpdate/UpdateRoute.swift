import Foundation

/// Why Pare leaves an update to the app or to Homebrew, with the sentence the row shows.
public struct UpdateRefusal: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        /// Pare installs no update itself; the app's updater checks what it downloads.
        case ownUpdater
        case homebrewUnreadable
        /// The app's feed is ahead of Homebrew's list.
        case homebrewHasNoNewerVersion
        case pinnedInHomebrew
    }

    public let reason: Reason
    public let text: String

    public init(reason: Reason, text: String) {
        self.reason = reason
        self.text = text
    }

    public static let ownUpdaterIsSafer = UpdateRefusal(reason: .ownUpdater, text: "It has its own updater.")

    public static let homebrewUnreadable = UpdateRefusal(
        reason: .homebrewUnreadable, text: "Pare couldn't ask Homebrew about this app."
    )

    /// Pare does not refresh Homebrew's list for this, so the sentence says how old the list is.
    public static func homebrewHasNoNewerVersion(of name: String, listDay: String?) -> UpdateRefusal {
        let text = "Homebrew has no newer version of \(name) yet."
        return UpdateRefusal(reason: .homebrewHasNoNewerVersion, text: listDay.map { "\(text) Its list is from \($0)." } ?? text)
    }

    public static func pinnedInHomebrew(_ name: String) -> UpdateRefusal {
        UpdateRefusal(reason: .pinnedInHomebrew, text: "\(name) is pinned in Homebrew, so it stays as it is.")
    }
}

/// Who updates one app or package.
public enum UpdateRoute: Sendable {
    /// Pare runs `brew upgrade` for this package.
    case homebrew(BrewOutdatedPackage)
    /// The store updates it; the address is the app's store page when the store gave one.
    case appStore(URL?)
    /// The app updates itself, or nothing can be done now; the refusal says which.
    case ownUpdater(UpdateRefusal)

    public static let appStoreReason = "From the App Store."

    public var package: BrewOutdatedPackage? {
        guard case .homebrew(let package) = self else { return nil }
        return package
    }

    public var refusal: UpdateRefusal? {
        guard case .ownUpdater(let refusal) = self else { return nil }
        return refusal
    }

    /// Why Pare does not run this update; nil when it does.
    public var reason: String? {
        switch self {
        case .homebrew: return nil
        case .appStore: return Self.appStoreReason
        case .ownUpdater(let refusal): return refusal.text
        }
    }
}

public enum UpdatePackageKind: String, Sendable {
    case formula, cask
}

/// One row of the update screen: an app, or a Homebrew package without one.
public struct UpdatePlanItem: Identifiable, Sendable {
    /// The app's path, or `formula:<name>` / `cask:<token>` for a package from Homebrew's list.
    public let id: String
    public let name: String
    public let app: InstalledApp?
    public let installedVersion: String
    public let newVersion: String
    public let route: UpdateRoute

    public var target: BrewTarget? { route.package?.target }
    public var packageKind: UpdatePackageKind? { route.package.map { $0.isFormula ? .formula : .cask } }
    /// A cask whose app updates itself; Upgrade All leaves these out, as `BrewListFiltering.brewManagedOutdated` does.
    public var updatesItself: Bool { route.package?.isAutoUpdate ?? false }
    /// Homebrew has the update, and only Terminal can give it the password it needs.
    public var needsPassword: Bool { route.package?.needsPassword ?? false }
    /// True when Pare runs the update; false when the row only hands over or explains.
    public var isRunByPare: Bool { route.package != nil && !needsPassword }

    public static func id(of target: BrewTarget) -> String {
        "\(target.isFormula ? UpdatePackageKind.formula.rawValue : UpdatePackageKind.cask.rawValue):\(target.token)"
    }

    private init(_ item: UpdatePlanItem, route: UpdateRoute) {
        (id, name, app, self.route) = (item.id, item.name, item.app, route)
        (installedVersion, newVersion) = (item.installedVersion, item.newVersion)
    }

    func needingPassword() -> UpdatePlanItem {
        route.package.map { UpdatePlanItem(self, route: .homebrew($0.needingPassword())) } ?? self
    }

    /// An app with the versions its own feed or the store gave.
    init(app: InstalledApp, own: UpdateInfo, route: UpdateRoute) {
        (id, name, self.app, self.route) = (app.id, app.name, app, route)
        (installedVersion, newVersion) = (app.version, own.displayVersion)
    }

    /// An app with the versions Homebrew gave.
    init(app: InstalledApp, package: BrewOutdatedPackage, route: UpdateRoute) {
        (id, name, self.app, self.route) = (app.id, app.name, app, route)
        (installedVersion, newVersion) = (package.installedVersions.joined(separator: ", "), package.currentVersion)
    }

    /// A row of Homebrew's Outdated list.
    init(package: BrewOutdatedPackage, app: InstalledApp?) {
        (id, name, self.app, route) = (Self.id(of: package.target), package.name, app, .homebrew(package))
        (installedVersion, newVersion) = (package.installedVersions.joined(separator: ", "), package.currentVersion)
    }
}

/// Every row of one update task, and the commands for the rows the user ticked.
public struct UpdatePlan: Sendable {
    public let items: [UpdatePlanItem]

    public init(items: [UpdatePlanItem]) {
        self.items = items
    }

    /// Every row Homebrew has the update for: the ones Pare runs, and the ones that need a password.
    public var homebrewItems: [UpdatePlanItem] { items.filter { $0.route.package != nil } }
    public var runItems: [UpdatePlanItem] { items.filter(\.isRunByPare) }
    public var passwordItems: [UpdatePlanItem] { items.filter(\.needsPassword) }
    public var handoffItems: [UpdatePlanItem] { items.filter { $0.route.package == nil } }

    /// The command for Terminal, or nil when none of these rows needs a password.
    public func passwordStep(for ids: Set<String>) -> BrewStep? {
        let chosen = passwordItems.filter { ids.contains($0.id) }.compactMap(\.route.package)
        return BrewBulkPlanning.passwordStep(for: Self.unique(chosen).map(\.target))
    }

    /// The same rows, with these packages left to Terminal: Homebrew asked for a password when Pare ran them.
    public func needingPassword(_ targets: Set<BrewTarget>) -> UpdatePlan {
        UpdatePlan(items: items.map { item in item.target.map(targets.contains) == true ? item.needingPassword() : item })
    }

    /// One package named alone, else one command per kind, each as `BrewBulkPlanning` builds it; never one that needs a password.
    public func brewSteps(for ids: Set<String>) -> [BrewStep] {
        let packages = Self.unique(runItems.filter { ids.contains($0.id) }.compactMap(\.route.package))
        return packages.count == 1 ? packages.map(BrewBulkPlanning.upgradeStep(for:)) : BrewBulkPlanning.upgradeSteps(for: packages)
    }

    /// By cask token, the app the user asked to update; Homebrew names no path for some casks.
    public func appPaths(for ids: Set<String>) -> [String: String] {
        let pairs = items.filter { ids.contains($0.id) }.compactMap { item -> (String, String)? in
            guard let package = item.route.package, !package.isFormula, let app = item.app else { return nil }
            return (package.name, app.path)
        }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    /// Two apps of one cask are one package.
    private static func unique(_ chosen: [BrewOutdatedPackage]) -> [BrewOutdatedPackage] {
        let firsts = Dictionary(chosen.enumerated().map { ($1.target, $0) }, uniquingKeysWith: { first, _ in first })
        return chosen.enumerated().filter { firsts[$1.target] == $0 }.map(\.element)
    }
}
