import Foundation

public struct BrewCask: Identifiable, Sendable {
    public let id: String
    public let token: String
    public let version: String
    public let autoUpdates: Bool
    public let installedAppNames: [String]
    public let installDate: Date?
    /// Spotlight's last-used metadata for a matching installed app bundle.
    /// `nil` means no matching application (or Spotlight has no activity data).
    public let lastUsed: Date?
    /// True when Homebrew records the cask as installed but none of its .app
    /// bundles are found in the standard application directories.  This happens
    /// when the app was removed manually (Trash / third-party uninstaller)
    /// without running `brew uninstall --cask`.
    public let isOrphaned: Bool
    /// Where Homebrew put each app; empty when it didn't say.
    public let installedAppPaths: [String]
    /// True only when apps are all the cask installed and every one of them was found.
    public let canLeaveHomebrew: Bool
    /// `brew uninstall` also deletes this cask's launch agents and daemons.
    public let removesLaunchItems: Bool
    /// What an upgrade that never finished left in Caskroom.
    public let upgradeLeftovers: Set<String>

    /// Apps that are not on disk now; Homebrew can also leave an empty folder in an app's place.
    public var missingAppNames: [String] {
        installedAppPaths
            .filter { !FileManager.default.fileExists(atPath: $0.hasSuffix(".app") ? $0 + "/Contents/Info.plist" : $0) }
            .map { ($0 as NSString).lastPathComponent }
    }

    /// True when an app this row calls gone is on disk now, so removing "only the record" would delete it.
    public var hasReturned: Bool {
        isOrphaned && installedAppPaths.contains { FileManager.default.fileExists(atPath: $0) }
    }

    public init(
        token: String,
        version: String,
        autoUpdates: Bool,
        installedAppNames: [String],
        installDate: Date?,
        lastUsed: Date? = nil,
        isOrphaned: Bool = false,
        installedAppPaths: [String] = [],
        canLeaveHomebrew: Bool = false,
        removesLaunchItems: Bool = false,
        upgradeLeftovers: Set<String> = []
    ) {
        self.id = token
        self.token = token
        self.version = version
        self.autoUpdates = autoUpdates
        self.installedAppNames = installedAppNames
        self.installDate = installDate
        self.lastUsed = lastUsed
        self.isOrphaned = isOrphaned
        self.installedAppPaths = installedAppPaths
        self.canLeaveHomebrew = canLeaveHomebrew
        self.removesLaunchItems = removesLaunchItems
        self.upgradeLeftovers = upgradeLeftovers
    }
}
