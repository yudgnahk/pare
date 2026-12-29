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
    /// Homebrew lists the cask but none of its apps exist, as after a removal without `brew uninstall`.
    public let isOrphaned: Bool
    /// Where Homebrew put each app; empty when it didn't say.
    public let installedAppPaths: [String]
    /// True only when apps are all the cask installed and every one of them was found.
    public let canLeaveHomebrew: Bool
    /// `brew uninstall` also deletes this cask's launch agents and daemons.
    public let removesLaunchItems: Bool
    /// `brew uninstall` also takes this cask's apps out of the login items.
    public let removesLoginItems: Bool
    /// Bundle IDs, some with `*`, of the apps `brew uninstall` quits or signals wherever they are.
    public let closedAppIDs: [String]
    /// `brew uninstall` ends an app with a signal, so it can't ask about unsaved work.
    public let sendsSignals: Bool
    /// What an upgrade that never finished left in Caskroom.
    public let upgradeLeftovers: Set<String>
    /// The version Homebrew would install now, when installing it always needs the user's password; else nil.
    public let passwordVersion: String?

    /// Apps that are not on disk now; Homebrew can also leave an empty folder in an app's place.
    public var missingAppNames: [String] {
        installedAppPaths
            .filter { !FileManager.default.fileExists(atPath: Self.proofPath(ofApp: $0)) }
            .map { ($0 as NSString).lastPathComponent }
    }

    /// The file that shows an app is really there.
    static func proofPath(ofApp path: String) -> String {
        path.hasSuffix(".app") ? path + "/Contents/Info.plist" : path
    }

    /// True when an app this row calls gone is on disk now, so removing "only the record" would delete it.
    public var hasReturned: Bool {
        isOrphaned && installedAppPaths.contains { FileManager.default.fileExists(atPath: $0) }
    }

    /// The one answer to "does only Homebrew's record go?", besides a login item; an app in `closedAppIDs` must not run either.
    public var removesOnlyRecord: Bool {
        isOrphaned && !hasReturned && !removesLaunchItems && !sendsSignals && upgradeLeftovers.isEmpty
    }

    /// True when the receipt shows that `brew uninstall` deletes no file besides the cask's apps.
    public var deletesOnlyApps: Bool { canLeaveHomebrew || isOrphaned }

    /// The first of `apps` that `brew uninstall` would close.
    public func appToQuit(among apps: [RunningApp]) -> RunningApp? {
        apps.first { app in
            guard let bundleID = app.bundleIdentifier else { return false }
            return closedAppIDs.contains { Self.matches(bundleID, pattern: $0) }
        }
    }

    /// As Homebrew matches: the whole ID, any case, `*` for anything.
    private static func matches(_ bundleID: String, pattern: String) -> Bool {
        let regex = NSRegularExpression.escapedPattern(for: pattern).replacingOccurrences(of: "\\*", with: ".*")
        return bundleID.range(of: "^(?:\(regex))$", options: [.regularExpression, .caseInsensitive]) != nil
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
        removesLoginItems: Bool = false,
        closedAppIDs: [String] = [],
        sendsSignals: Bool = false,
        upgradeLeftovers: Set<String> = [],
        passwordVersion: String? = nil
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
        self.removesLoginItems = removesLoginItems
        self.closedAppIDs = closedAppIDs
        self.sendsSignals = sendsSignals
        self.upgradeLeftovers = upgradeLeftovers
        self.passwordVersion = passwordVersion
    }
}
