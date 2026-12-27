import Foundation
import PareCore

/// What an entry point asks the update screen to review.
struct UpgradeRequest {
    /// How ticks become commands, so each button runs what it ran before.
    enum Commands {
        /// One command per kind, naming every ticked package: Upgrade All, Upgrade These.
        case perKind
        /// One command per ticked package: a row's own button, Upgrade Selected, Update in Apps.
        case perPackage
    }

    /// Whose content area the Review covers.
    let destination: AppDestination
    let plan: UpdatePlan
    /// Ids of the rows that start ticked.
    let ticked: Set<String>
    let commands: Commands
    /// By cask token, the app the user asked to update; Homebrew names no path for some casks.
    var appPaths: [String: String] = [:]
    /// By cask token, an app to draw the row's icon from; it changes nothing else.
    var iconPaths: [String: String] = [:]
}

/// The waiting Review of an update task: its rows and ticks.
struct UpdateReview {
    let destination: AppDestination
    private(set) var plan: UpdatePlan
    private(set) var ticked: Set<String>
    let commands: UpgradeRequest.Commands
    let appPaths: [String: String]
    let iconPaths: [String: String]
    /// Tokens of the casks whose app is open now.
    var openCasks: Set<String> = []

    init(_ request: UpgradeRequest) {
        (destination, plan, commands, appPaths) = (request.destination, request.plan, request.commands, request.appPaths)
        iconPaths = request.iconPaths
        ticked = request.ticked.intersection(request.plan.homebrewItems.map(\.id))
    }

    /// What Pare runs.
    var tickedItems: [UpdatePlanItem] { plan.runItems.filter { ticked.contains($0.id) } }
    /// What the command for Terminal names.
    var tickedPasswordItems: [UpdatePlanItem] { plan.passwordItems.filter { ticked.contains($0.id) } }
    var caskTokens: [String] { plan.homebrewItems.compactMap(\.target).filter { !$0.isFormula }.map(\.token) }

    /// Exactly what runs: rebuilt from the ticks each time.
    var steps: [BrewStep] {
        switch commands {
        case .perKind: return plan.brewSteps(for: ticked)
        case .perPackage: return tickedItems.flatMap { plan.brewSteps(for: [$0.id]) }
        }
    }

    /// Shown for Terminal and never run.
    var passwordStep: BrewStep? { plan.passwordStep(for: ticked) }

    /// Only for casks that are ticked.
    var runAppPaths: [String: String] {
        let tokens = Set(tickedItems.compactMap(\.target).filter { !$0.isFormula }.map(\.token))
        return plan.appPaths(for: ticked).merging(appPaths.filter { tokens.contains($0.key) }) { _, asked in asked }
    }

    func toggling(_ id: String) -> UpdateReview {
        guard plan.homebrewItems.contains(where: { $0.id == id }) else { return self }
        var next = self
        next.ticked = ticked.symmetricDifference([id])
        return next
    }

    /// The same rows as far as the list still offers them: a package that is gone or pinned leaves.
    func limited(to list: UpdatePlan) -> UpdateReview {
        // The list knows nothing of a password Homebrew asked for during the last run; another version may not need it.
        let known = plan.passwordItems.filter { old in list.items.contains { $0.target == old.target && $0.newVersion == old.newVersion } }
        let current = list.needingPassword(Set(known.compactMap(\.target)))
        let pairs = current.items.compactMap { item in item.target.map { ($0, item) } }
        let offered = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
        var next = self
        next.plan = UpdatePlan(items: plan.items.compactMap { item in
            guard let target = item.target else { return item }
            // A row asked for in Apps is keyed by its app, so it stays itself while Homebrew still offers its package.
            return offered[target].map { $0.id == item.id ? $0 : item }
        })
        next.ticked = ticked.intersection(next.plan.items.map(\.id))
        return next
    }
}

/// The words of an update Review; pure, so each state can be tested.
struct UpdateReviewText {
    struct Row: Identifiable, Equatable {
        let id: String
        let name: String
        /// An app whose icon to show; nil for a formula or a cask without a known app.
        let appPath: String?
        let installed: String
        let new: String
        /// "formula" or "cask".
        let kind: String
        let updatesItself: Bool
        let isOpen: Bool
        let isTicked: Bool
        /// Listed apart: its tick only puts it in the command for Terminal.
        let needsPassword: Bool
    }

    static let selfUpdatingTitle = "Update themselves"
    static let notIncluded = "Not included"
    static let passwordTitle = "Needs your password"
    static let notRunByPare = "Not run by Pare"
    static let passwordHelp = "The installer needs your password. Pare never asks for it."
    static let passwordCommandTitle = "Run this in Terminal"
    static let nothingLeft = "Nothing left to upgrade."
    static let open = "Open"
    static let openHelp = "This app is open. Homebrew may quit it."
    static let symbol = "arrow.up.circle"
    /// Every SF Symbol this type names; a test checks that each one exists.
    static let symbols = [symbol, "terminal", "chevron.right", "chevron.down", "arrow.right"]

    let review: UpdateReview
    let steps: [BrewStep]

    init(_ review: UpdateReview) {
        (self.review, steps) = (review, review.steps)
    }

    private var tickedCount: Int { review.tickedItems.count }
    /// Apps speaks of apps and updates; Homebrew's tab of packages and upgrades.
    private var isForApps: Bool { review.destination == .apps }
    private var handoffCount: Int { review.plan.handoffItems.count }
    private var passwordItems: [UpdatePlanItem] { review.tickedPasswordItems }

    var title: String {
        guard isForApps else {
            return Self.title(runsNothing ? passwordItems : review.tickedItems, in: review, verb: "Upgrade", noun: "packages")
        }
        return Self.title(review.tickedItems + passwordItems + review.plan.handoffItems, in: review, verb: "Update", noun: "apps")
    }

    var runningTitle: String {
        let (verb, noun) = isForApps ? ("Updating", "apps") : ("Upgrading", "packages")
        guard tickedCount == 1, let item = review.tickedItems.first else { return "\(verb) \(tickedCount) \(noun)" }
        return "\(verb) \(Self.name(of: item, in: review))"
    }

    private static func title(_ items: [UpdatePlanItem], in review: UpdateReview, verb: String, noun: String) -> String {
        guard items.count == 1, let item = items.first else {
            return items.isEmpty ? "\(verb) \(noun)" : "\(verb) \(items.count) \(noun)"
        }
        return "\(verb) \(name(of: item, in: review))"
    }

    /// "4 formulae · 2 casks" of what is ticked; in Apps, who does what; then what needs the password.
    var facts: String {
        let password = passwordItems.count
        let parts = (isForApps ? appFacts : packageFacts)
            + (password == 0 ? [] : ["\(password) \(password == 1 ? "needs" : "need") your password"])
        return parts.isEmpty ? "Nothing is ticked." : parts.joined(separator: " · ")
    }

    private var appFacts: [String] {
        [
            tickedCount == 0 ? nil : "\(tickedCount) with Homebrew",
            handoffCount == 0 ? nil : "\(handoffCount) for you to finish",
        ].compactMap { $0 }
    }

    private var packageFacts: [String] {
        let formulae = review.tickedItems.filter { $0.packageKind == .formula }.count
        let casks = tickedCount - formulae
        return [
            formulae == 0 ? nil : (formulae == 1 ? "1 formula" : "\(formulae) formulae"),
            casks == 0 ? nil : (casks == 1 ? "1 cask" : "\(casks) casks"),
        ].compactMap { $0 }
    }

    var rows: [Row] { review.plan.runItems.filter { !$0.updatesItself }.map(row) }
    var selfUpdating: [Row] { review.plan.runItems.filter(\.updatesItself).map(row) }
    var passwordRows: [Row] { review.plan.passwordItems.map(row) }
    var passwordNote: String { passwordItems.isEmpty ? Self.notIncluded : Self.notRunByPare }
    /// The one command for the ticked `passwordRows`, shown and copied, never run.
    var passwordCommandLines: [String] { review.passwordStep.map { ["brew " + $0.command.joined(separator: " ")] } ?? [] }
    /// Said beside the group's title until the user ticks one of its rows.
    var selfUpdatingNote: String? { selfUpdating.contains(where: \.isTicked) ? nil : Self.notIncluded }
    var isEmpty: Bool { review.plan.items.isEmpty }
    /// Only rows the user finishes: no commands of Pare's, no primary.
    var runsNothing: Bool { review.plan.runItems.isEmpty && !isEmpty }
    /// Named only where the screen has, or could have, a second group.
    var homebrewTitle: String? { isForApps && !review.plan.runItems.isEmpty ? UpdateHandoffText.homebrewTitle : nil }

    /// The notes and warnings, on the same conditions as every other Homebrew request.
    private var asked: HomebrewManagerViewModel.PendingConfirmation {
        HomebrewManagerViewModel.PendingConfirmation(action: .upgradePackages, steps: steps)
    }

    var notes: [String] { asked.facts }
    /// Homebrew quits open apps from Terminal too.
    var warnings: [String] { passwordItems.isEmpty ? asked.warnings : [BrewUninstallReviewText.quitWarning] }
    var commandLines: [String] { steps.map { "brew " + $0.command.joined(separator: " ") } }
    var commandsTitle: String { "Commands (\(steps.count))" }
    var primaryTitle: String { "\(isForApps ? "Update" : "Upgrade") \(tickedCount)" }
    var canConfirm: Bool { !steps.isEmpty }

    /// What each row of the run is called, when that is not the token.
    var names: [BrewTarget: String] {
        let pairs = (review.tickedItems + passwordItems).compactMap { item in item.target.map { ($0, Self.name(of: item, in: review)) } }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    private func row(_ item: UpdatePlanItem) -> Row {
        let token = item.packageKind == .cask ? item.target?.token : nil
        return Row(
            id: item.id, name: Self.name(of: item, in: review), appPath: Self.appPath(of: item, in: review),
            installed: item.installedVersion, new: item.newVersion, kind: item.packageKind?.rawValue ?? "",
            updatesItself: item.updatesItself, isOpen: token.map(review.openCasks.contains) ?? false,
            isTicked: review.ticked.contains(item.id), needsPassword: item.needsPassword
        )
    }

    private static func appPath(of item: UpdatePlanItem, in review: UpdateReview) -> String? {
        guard item.packageKind == .cask, let token = item.target?.token else { return nil }
        return review.appPaths[token] ?? item.app?.path ?? review.iconPaths[token]
    }

    /// The app's name when the user asked for an app, else the package's.
    private static func name(of item: UpdatePlanItem, in review: UpdateReview) -> String {
        if let app = item.app { return app.name }
        guard let path = item.target.flatMap({ review.appPaths[$0.token] }) else { return item.name }
        return URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }
}
