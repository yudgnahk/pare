import Foundation

public struct BrewOutdatedPackage: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let installedVersions: [String]
    public let currentVersion: String
    public let pinned: Bool
    public let isAutoUpdate: Bool
    public let isFormula: Bool
    /// Installing `currentVersion` needs the user's password, so only Terminal can upgrade it.
    public let needsPassword: Bool

    public var target: BrewTarget { BrewTarget(token: name, isFormula: isFormula) }

    public init(
        name: String,
        installedVersions: [String],
        currentVersion: String,
        pinned: Bool,
        isAutoUpdate: Bool,
        isFormula: Bool,
        needsPassword: Bool = false
    ) {
        self.id = name
        self.name = name
        self.installedVersions = installedVersions
        self.currentVersion = currentVersion
        self.pinned = pinned
        self.isAutoUpdate = isAutoUpdate
        self.isFormula = isFormula
        self.needsPassword = needsPassword
    }

    func needingPassword() -> BrewOutdatedPackage {
        BrewOutdatedPackage(
            name: name, installedVersions: installedVersions, currentVersion: currentVersion,
            pinned: pinned, isAutoUpdate: isAutoUpdate, isFormula: isFormula, needsPassword: true
        )
    }
}
