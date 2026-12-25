import Foundation
import PareCore

// MARK: - What a Review asks, and what a batch runs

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
        /// The casks as the user saw them; a reload while the Review is open must not change what was agreed to.
        var casks: [BrewCask] = []
        /// By cask token, an app the user asked to update; Homebrew names no path for some casks.
        private(set) var appPaths: [String: String] = [:]
        /// Uninstall only: the casks' apps that were open when the Review last looked.
        private(set) var openApps: [CaskOpenApps] = []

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

        /// What the title does not say, one line per fact; an uninstall says it on its Review.
        var facts: [String] {
            switch action {
            case .uninstallFormulae, .uninstallCasks: return []
            // Homebrew adds outdated formulae that need these or that these need.
            case .upgradePackages: return targets.contains(where: \.isFormula) ? ["Homebrew may also upgrade related packages."] : []
            case .adoptApps: return ["Homebrew will manage these apps."]
            }
        }

        var warnings: [String] {
            // Homebrew quits a cask's running app before it upgrades it.
            let upgradesCask = action == .upgradePackages && targets.contains { !$0.isFormula }
            return upgradesCask ? [BrewUninstallReviewText.quitWarning] : []
        }

        /// Homebrew is being asked again; its last answer stays on screen.
        private(set) var isRechecking = false

        var isChecking: Bool { !candidates.isEmpty && (verdicts == nil || isRechecking) }
        var canConfirm: Bool { !isChecking && !steps.isEmpty }

        /// Leaves only the apps Homebrew can take over.
        mutating func resolve(_ verdicts: [String: AdoptVerdict]) {
            self.verdicts = verdicts
            isRechecking = false
            steps = candidates.filter { verdicts[$0.caskToken]?.canAdopt == true }.map(BrewBulkPlanning.adoptStep(for:))
        }

        func rechecking() -> PendingConfirmation {
            var next = self
            next.isRechecking = true
            return next
        }

        func looking(at apps: [RunningApp]) -> PendingConfirmation {
            guard action == .uninstallCasks else { return self }
            var next = self
            next.openApps = casks.map { CaskOpenApps(cask: $0, apps: apps) }
            return next
        }

        var targets: [BrewTarget] { steps.flatMap(\.targets) }
        var names: [String] { targets.map(\.name) }
        var commands: [[String]] { steps.map(\.command) }
    }
}
