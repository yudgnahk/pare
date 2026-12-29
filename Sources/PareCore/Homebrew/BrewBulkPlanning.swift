import Foundation

/// Plans Homebrew bulk actions, without UI so PareCore tests can cover it.
public enum BrewBulkPlanning {

    public static func upgradeStep(for package: BrewOutdatedPackage) -> BrewStep {
        BrewStep(arguments: package.isFormula ? ["upgrade"] : ["upgrade", "--cask"], targets: [package.target])
    }

    /// For Terminal only; Pare never runs it.
    public static func passwordStep(for casks: [BrewTarget]) -> BrewStep? {
        casks.isEmpty ? nil : BrewStep(arguments: ["upgrade", "--cask"], targets: casks)
    }

    public static func uninstallStep(for formula: BrewFormula) -> BrewStep {
        BrewStep(arguments: ["uninstall"], targets: [BrewTarget(token: formula.name, isFormula: true)])
    }

    public static func uninstallStep(for cask: BrewCask) -> BrewStep {
        BrewStep(arguments: ["uninstall", "--cask"], targets: [BrewTarget(token: cask.token, isFormula: false)])
    }

    public static func adoptStep(for candidate: MigrationCandidate) -> BrewStep {
        BrewStep(
            arguments: ["install", "--cask", "--adopt"],
            targets: [BrewTarget(name: candidate.appName, token: candidate.caskToken, isFormula: false)]
        )
    }

    /// Packages that can actually be upgraded (excludes pinned).
    public static func upgradeablePackages(
        from packages: [BrewOutdatedPackage]
    ) -> [BrewOutdatedPackage] {
        packages.filter { !$0.pinned }
    }

    /// IDs safe to include in outdated multi-select (excludes pinned).
    public static func selectableOutdatedIDs(
        from packages: [BrewOutdatedPackage]
    ) -> [String] {
        upgradeablePackages(from: packages).map(\.id)
    }

    /// Upgrade All: exactly these packages by name, because plain `brew upgrade` also takes some self-updating casks.
    public static func upgradeSteps(for packages: [BrewOutdatedPackage]) -> [BrewStep] {
        let upgradeable = upgradeablePackages(from: packages)
        return [("--formula", true), ("--cask", false)].compactMap { flag, isFormula in
            let targets = upgradeable.filter { $0.isFormula == isFormula }.map(\.target)
            return targets.isEmpty ? nil : BrewStep(arguments: ["upgrade", flag], targets: targets)
        }
    }

    /// Preview lines for confirmation UI: `"brew …"` strings, capped with remainder.
    public static func commandPreviewLines(
        commands: [[String]],
        maxVisible: Int = 5
    ) -> [String] {
        guard !commands.isEmpty else { return [] }
        let visible = commands.prefix(max(1, maxVisible)).map { args in
            "brew \(args.joined(separator: " "))"
        }
        let remainder = commands.count - visible.count
        if remainder > 0 {
            return visible + ["… and \(remainder) more"]
        }
        return Array(visible)
    }

    /// Pattern summary for mixed multi-item batches (e.g. upgrade formula vs cask).
    public static func commandPatternSummary(commands: [[String]]) -> String? {
        guard commands.count > 1 else { return nil }
        var formulaUpgrades = 0
        var caskUpgrades = 0
        var formulaUninstalls = 0
        var caskUninstalls = 0
        var adopts = 0
        var other = 0

        for args in commands {
            switch args.first {
            case "upgrade" where args.contains("--cask"):
                caskUpgrades += 1
            case "upgrade":
                formulaUpgrades += 1
            case "uninstall" where args.contains("--cask"):
                caskUninstalls += 1
            case "uninstall":
                formulaUninstalls += 1
            case "install" where args.contains("--adopt"):
                adopts += 1
            default:
                other += 1
            }
        }

        var parts: [String] = []
        if formulaUpgrades > 0 { parts.append("\(formulaUpgrades)× upgrade formula") }
        if caskUpgrades > 0 { parts.append("\(caskUpgrades)× upgrade --cask") }
        if formulaUninstalls > 0 { parts.append("\(formulaUninstalls)× uninstall formula") }
        if caskUninstalls > 0 { parts.append("\(caskUninstalls)× uninstall --cask") }
        if adopts > 0 { parts.append("\(adopts)× adopt") }
        if other > 0 { parts.append("\(other)× other") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
