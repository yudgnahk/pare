import Foundation
import PareCore

/// Words of the Homebrew uninstall Review; pure, so each state can be tested.
struct BrewUninstallReviewText: Equatable {
    typealias Pending = HomebrewManagerViewModel.PendingConfirmation

    struct Line: Equatable, Identifiable {
        let title: String
        var detail: String? = nil
        var id: String { title }
    }

    struct CaskRow: Equatable, Identifiable {
        let id: String
        let name: String
        let version: String
        /// For the icon and the path line; nil when Homebrew named no path.
        let appPath: String?
        let removedTitle: String
        var removedDetail: String? = nil
        let removed: [Line]
        /// Empty when Pare can't tell what the cask's own steps delete.
        let stays: [Line]

        /// The closed row of a batch.
        var summary: String {
            removed.isEmpty ? "\(removedTitle). \(BrewUninstallReviewText.appGone)" : removed.map(\.title).joined(separator: " · ")
        }
    }

    static let removedTitle = "Removed for good by Homebrew"
    static let staysTitle = "Stays on this Mac"
    static let recordTitle = "Homebrew's record"
    static let recordAndLoginItemTitle = "Homebrew's record and the app's login item"
    static let appGone = "The app is gone already."
    static let nothingElse = "Nothing else is removed."
    static let permanent = "Skips the Trash. Can't be undone."
    static let quitWarning = "Homebrew may quit open apps. Save your work first."
    static let libraryData = Line(title: "Its data in your Library", detail: "Homebrew leaves it. Pare never passes --zap.")
    static let unknownSteps = Line(title: "Anything else its uninstall steps name", detail: "Pare can't list that.")
    static let unknownCask = Line(title: "What the cask installed", detail: "Pare can't list that.")
    static let upgradeLeftovers = Line(
        title: "Leftovers of an unfinished upgrade", detail: "May hold the old version of the app."
    )

    let title: String
    let facts: String
    let primaryTitle: String
    let casks: [CaskRow]
    let formulae: [String]
    /// Pinned above the footer.
    let warnings: [String]

    /// Nil for every action that is not an uninstall.
    init?(_ pending: Pending) {
        switch pending.action {
        case .uninstallFormulae: self.init(formulae: pending.names)
        case .uninstallCasks: self.init(casks: pending.casks, names: pending.names, openApps: pending.openApps)
        case .upgradePackages, .adoptApps: return nil
        }
    }

    private init(formulae: [String]) {
        title = formulae.count == 1 ? "Uninstall \(formulae[0])" : "Uninstall \(formulae.count) formulae"
        facts = Self.facts(count: formulae.count)
        primaryTitle = "Uninstall Formulae"
        casks = []
        self.formulae = formulae
        warnings = [Self.permanent]
    }

    private init(casks: [BrewCask], names: [String], openApps: [CaskOpenApps]) {
        let onlyRecords = !casks.isEmpty && casks.allSatisfy(\.removesOnlyRecord)
        let name = casks.first.map(Self.name(of:)) ?? names.first ?? ""
        let many = casks.count > 1
        if onlyRecords {
            title = many ? "Remove \(casks.count) records from Homebrew" : "Remove \(name) from Homebrew"
            facts = many ? "The apps are gone already." : Self.appGone
            primaryTitle = many ? "Remove Records" : "Remove Record"
            warnings = []
        } else {
            title = many ? "Uninstall \(casks.count) casks from Homebrew" : "Uninstall \(name) from Homebrew"
            facts = Self.facts(count: casks.count)
            primaryTitle = "Uninstall Casks"
            let quitsApps = casks.contains { !$0.closedAppIDs.isEmpty }
            warnings = [Self.permanent] + Self.openWarnings(openApps) + (quitsApps ? [Self.quitWarning] : [])
        }
        self.casks = casks.map(Self.row(of:))
        formulae = []
    }

    /// Names the open apps: the ones that hold their cask back, then the ones Homebrew quits.
    private static func openWarnings(_ openApps: [CaskOpenApps]) -> [String] {
        let (left, quit) = (openApps.flatMap(\.leftOpen), openApps.flatMap(\.quitByHomebrew))
        return [
            left.isEmpty ? nil : isOpen(left) + (left.count == 1 ? " Quit it first, or Pare skips it." : " Quit them first, or Pare skips them."),
            quit.isEmpty ? nil : isOpen(quit) + (quit.count == 1 ? " Homebrew quits it." : " Homebrew quits them."),
        ].compactMap { $0 }
    }

    private static func isOpen(_ apps: [String]) -> String {
        "\(apps.joined(separator: ", ")) \(apps.count == 1 ? "is" : "are") open."
    }

    /// "Uninstalling Paint from Homebrew": the same words while it runs.
    var runningTitle: String {
        for (verb, running) in [("Uninstall ", "Uninstalling "), ("Remove ", "Removing ")] where title.hasPrefix(verb) {
            return running + title.dropFirst(verb.count)
        }
        return title
    }

    private static func facts(count: Int) -> String {
        "Homebrew removes \(count == 1 ? "it" : "them") · no Trash, no Undo"
    }

    static func name(of cask: BrewCask) -> String {
        guard cask.installedAppNames.count == 1, let app = cask.installedAppNames.first else { return cask.token }
        return app.hasSuffix(".app") ? String(app.dropLast(4)) : app
    }

    private static func row(of cask: BrewCask) -> CaskRow {
        let path = cask.installedAppPaths.count == 1 ? cask.installedAppPaths.first : nil
        if cask.removesOnlyRecord {
            return CaskRow(
                id: cask.token, name: name(of: cask), version: cask.version, appPath: path,
                removedTitle: cask.removesLoginItems ? recordAndLoginItemTitle : recordTitle, removedDetail: nothingElse,
                removed: [], stays: []
            )
        }
        return CaskRow(
            id: cask.token, name: name(of: cask), version: cask.version, appPath: path,
            removedTitle: removedTitle, removed: removedLines(of: cask),
            stays: cask.deletesOnlyApps ? [libraryData] : []
        )
    }

    private static func removedLines(of cask: BrewCask) -> [Line] {
        let isGone = cask.isOrphaned && !cask.hasReturned
        let main = isGone ? Line(title: recordTitle, detail: appGone) : appLine(of: cask)
        return [
            main,
            backgroundItems(of: cask),
            cask.upgradeLeftovers.isEmpty ? nil : upgradeLeftovers,
            cask.deletesOnlyApps || cask.installedAppNames.isEmpty ? nil : unknownSteps,
        ].compactMap { $0 }
    }

    private static func appLine(of cask: BrewCask) -> Line {
        guard !cask.installedAppNames.isEmpty else { return unknownCask }
        let places = cask.installedAppPaths.isEmpty ? cask.installedAppNames : cask.installedAppPaths
        return Line(title: cask.installedAppNames.count == 1 ? "The app" : "Its apps", detail: places.joined(separator: ", "))
    }

    /// Named only when the cask's own steps say so.
    private static func backgroundItems(of cask: BrewCask) -> Line? {
        let kinds = (cask.removesLoginItems ? ["login item"] : [])
            + (cask.removesLaunchItems ? ["launch agents or daemons"] : [])
        return kinds.isEmpty ? nil : Line(title: "Its background items", detail: kinds.joined(separator: ", "))
    }
}
