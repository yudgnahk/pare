import Foundation

/// Checks for outdated Homebrew packages via `brew outdated --json=v2 --greedy`.
public struct BrewOutdatedChecker: Sendable {

    static let arguments = ["outdated", "--json=v2", "--greedy"]

    private let runner: BrewRunner

    public init(runner: BrewRunner = .shared) {
        self.runner = runner
    }

    /// Raw answer, so it can run beside `brew info`; `parse` turns it into packages.
    func output() async throws -> String {
        try await runner.run(Self.arguments)
    }

    /// All outdated packages, pinned ones marked. `brew outdated` never says which casks update themselves, so that comes from `brew info`.
    static func parse(_ output: String, installedCasks: [BrewCask]) throws -> [BrewOutdatedPackage] {
        guard let root = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any] else {
            throw BrewError.unreadableOutput
        }
        let updatesItself = Dictionary(installedCasks.map { ($0.token, $0.autoUpdates) }, uniquingKeysWith: { $0 || $1 })
        let passwordVersions = Dictionary(
            installedCasks.compactMap { cask in cask.passwordVersion.map { (cask.token, $0) } }, uniquingKeysWith: { first, _ in first }
        )
        let formulae = (root["formulae"] as? [[String: Any]] ?? []).compactMap { package($0, isFormula: true) }
        let casks = (root["casks"] as? [[String: Any]] ?? []).compactMap { item -> BrewOutdatedPackage? in
            let name = item["name"] as? String ?? ""
            return package(
                item, isFormula: false,
                // A cask `brew info` did not list stays out of Upgrade All.
                isAutoUpdate: updatesItself[name] ?? true,
                passwordVersion: passwordVersions[name]
            )
        }
        return (formulae + casks).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func package(
        _ item: [String: Any], isFormula: Bool, isAutoUpdate: Bool = false, passwordVersion: String? = nil
    ) -> BrewOutdatedPackage? {
        guard let name = item["name"] as? String,
              let current = item["current_version"] as? String else { return nil }
        // Older Homebrew versions sent one string for casks.
        let installed = item["installed_versions"] as? [String]
            ?? (item["installed_versions"] as? String).map { [$0] } ?? []
        return BrewOutdatedPackage(
            name: name,
            installedVersions: installed,
            currentVersion: current,
            pinned: item["pinned"] as? Bool ?? false,
            isAutoUpdate: isAutoUpdate,
            isFormula: isFormula,
            // Known only for the version `brew info` described.
            needsPassword: passwordVersion == current
        )
    }
}
