import Foundation
import PareCore

// MARK: - What the confirmation sheet asks

extension HomebrewManagerViewModel {
    enum ConfirmationAction: String, Identifiable {
        case uninstallFormulae, uninstallCasks, upgradePackages, adoptApps

        var id: String { rawValue }
        var title: String {
            switch self {
            case .uninstallFormulae: return "Uninstall Formulae"
            case .uninstallCasks: return "Uninstall Casks"
            case .upgradePackages: return "Upgrade Packages"
            case .adoptApps: return "Adopt Apps"
            }
        }
        var batchKind: BrewBatchKind {
            switch self {
            case .uninstallFormulae, .uninstallCasks: return .uninstall
            case .upgradePackages: return .upgrade
            case .adoptApps: return .adopt
            }
        }
    }

    struct PendingConfirmation: Identifiable {
        let id = UUID()
        let action: ConfirmationAction
        private(set) var steps: [BrewStep]
        /// Adopt only: the apps, and what Homebrew says about each by cask; nil until it has answered.
        private(set) var candidates: [MigrationCandidate] = []
        private(set) var verdicts: [String: AdoptVerdict]?
        /// The casks as the user saw them; a reload while the sheet is open must not change what was agreed to.
        var casks: [BrewCask] = []
        /// By cask token, an app the user asked to update; Homebrew names no path for some casks.
        private(set) var appPaths: [String: String] = [:]

        /// Checked right before each command, because the app may be back since the list was read.
        func hasReturned(_ target: BrewTarget) -> Bool {
            casks.contains { $0.token == target.token && $0.hasReturned }
        }

        /// Another copy of an app that is gone, or another product, that `brew uninstall` would close.
        func appToQuit(for target: BrewTarget, among apps: [RunningApp]) -> RunningApp? {
            casks.first { $0.token == target.token && $0.isOrphaned }?.appToQuit(among: apps)
        }

        init(action: ConfirmationAction, steps: [BrewStep], casks: [BrewCask] = [], appPaths: [String: String] = [:]) {
            (self.action, self.steps) = (action, steps)
            (self.casks, self.appPaths) = (casks, appPaths)
        }

        init(adopting candidates: [MigrationCandidate]) {
            self.init(action: .adoptApps, steps: candidates.map(BrewBulkPlanning.adoptStep(for:)))
            self.candidates = candidates
        }

        private var isUninstall: Bool { action.batchKind == .uninstall }
        private var removesRecordsOnly: Bool { !casks.isEmpty && casks.allSatisfy(\.removesOnlyRecord) }

        /// What the title does not say, one line per fact.
        var facts: [String] {
            switch action {
            case .uninstallFormulae: return []
            // Homebrew adds outdated formulae that need these or that these need.
            case .upgradePackages: return targets.contains(where: \.isFormula) ? ["Homebrew may also upgrade related packages."] : []
            case .uninstallCasks: return [uninstallCasksFact]
            case .adoptApps: return ["Homebrew will manage these apps."]
            }
        }

        private var uninstallCasksFact: String {
            let removesLoginItems = casks.contains(where: \.removesLoginItems)
            if removesRecordsOnly {
                return (removesLoginItems ? "Removes Homebrew's record and the app's login item." : "Removes only Homebrew's record.")
                    + " The app is gone already."
            }
            let removesItems = removesLoginItems || casks.contains(where: \.removesLaunchItems)
            guard !casks.isEmpty, casks.allSatisfy({ $0.isOrphaned && !$0.hasReturned }) else {
                return removesItems ? "Also removes their apps and background items." : "Also removes their apps."
            }
            return "The app is gone already." + (removesItems ? " Also removes its background items." : "")
        }

        private static let quitWarning = "Homebrew may quit open apps. Save your work first."

        var warnings: [String] {
            if isUninstall {
                guard !removesRecordsOnly else { return [] }
                let quitsApps = casks.contains { !$0.closedAppIDs.isEmpty }
                return ["Skips the Trash. Can't be undone."] + (quitsApps ? [Self.quitWarning] : [])
            }
            // Homebrew quits a cask's running app before it upgrades it.
            let upgradesCask = action == .upgradePackages && targets.contains { !$0.isFormula }
            return upgradesCask ? [Self.quitWarning] : []
        }

        var isChecking: Bool { !candidates.isEmpty && verdicts == nil }
        var canConfirm: Bool { !isChecking && !steps.isEmpty }

        /// Leaves only the apps Homebrew can take over.
        mutating func resolve(_ verdicts: [String: AdoptVerdict]) {
            self.verdicts = verdicts
            steps = candidates.filter { verdicts[$0.caskToken]?.canAdopt == true }.map(BrewBulkPlanning.adoptStep(for:))
        }

        var targets: [BrewTarget] { steps.flatMap(\.targets) }
        var names: [String] { targets.map(\.name) }
        var commands: [[String]] { steps.map(\.command) }
    }
}
