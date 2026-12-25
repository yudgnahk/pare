import Foundation

/// A cask whose upgrade lost its app or did not finish. Homebrew does not repair it by itself.
public struct CaskRepair: Sendable, Equatable {
    public let token: String
    /// One short sentence on what is wrong.
    public let text: String

    /// Nil when the cask is whole; what lay in Caskroom before the upgrade is not its fault.
    init?(cask: BrewCask, leftoversBefore: Set<String> = []) {
        let missing = cask.missingAppNames
        if !missing.isEmpty {
            text = Self.missingText(missing)
        } else if cask.version.hasSuffix(HomebrewCaskroom.upgradeSuffix) || !cask.upgradeLeftovers.isSubset(of: leftoversBefore) {
            text = "The upgrade of \(cask.token) did not finish."
        } else {
            return nil
        }
        token = cask.token
    }

    init(token: String, missing: [String]) {
        self.token = token
        text = Self.missingText(missing)
    }

    private static func missingText(_ names: [String]) -> String {
        "\(names.joined(separator: ", ")) \(names.count == 1 ? "is" : "are") missing."
    }

    /// `--force` also clears what the stopped upgrade left in Caskroom.
    public static func command(for tokens: [String]) -> String {
        (["brew reinstall --cask --force"] + tokens).joined(separator: " ")
    }
}
