import Foundation

/// What Homebrew has installed and what it calls outdated, read together.
public struct BrewState: Sendable {
    public let formulae: [BrewFormula]
    public let casks: [BrewCask]
    public let outdated: [BrewOutdatedPackage]

    public init(formulae: [BrewFormula], casks: [BrewCask], outdated: [BrewOutdatedPackage]) {
        self.formulae = formulae
        self.casks = casks
        self.outdated = outdated
    }

    /// Throws rather than returning an empty list, which would read as "all removed" or "all up to date".
    public static func read(runner: BrewRunner = .shared, showAllFormulae: Bool = false) async throws -> BrewState {
        async let installed = BrewInventory(runner: runner).scan(showAll: showAllFormulae)
        async let outdatedOutput = BrewOutdatedChecker(runner: runner).output()
        let (formulae, casks) = try await installed
        let outdated = try BrewOutdatedChecker.parse(try await outdatedOutput, installedCasks: casks)
        return BrewState(formulae: formulae, casks: casks, outdated: outdated)
    }
}
