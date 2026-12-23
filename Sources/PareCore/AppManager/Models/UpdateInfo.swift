import Foundation

public enum UpdateChannel: String, Sendable {
    case sparkle
    case mas
}

public struct UpdateInfo: Sendable {
    public let bundleID: String
    public let installedVersion: String
    public let availableVersion: String
    /// What people know the new version as; feeds are compared by build number.
    public let displayVersion: String
    public let channel: UpdateChannel
    /// Direct link to the appcast item download (Sparkle) or MAS deep link.
    public let updateURL: URL?

    /// True when the available version is strictly newer than the installed one.
    public var hasUpdate: Bool {
        AppVersionOrder.isNewer(availableVersion, than: installedVersion)
    }

    public init(
        bundleID: String,
        installedVersion: String,
        availableVersion: String,
        displayVersion: String? = nil,
        channel: UpdateChannel,
        updateURL: URL? = nil
    ) {
        self.bundleID = bundleID
        self.installedVersion = installedVersion
        self.availableVersion = availableVersion
        self.displayVersion = displayVersion ?? availableVersion
        self.channel = channel
        self.updateURL = updateURL
    }
}

/// Result of one update check.
public struct UpdateCheckReport: Sendable {
    /// By app path; includes apps that are up to date.
    public let updates: [String: UpdateInfo]
    /// Apps whose feed or store page answered.
    public let checkedCount: Int
    public let appCount: Int

    public init(updates: [String: UpdateInfo], checkedCount: Int, appCount: Int) {
        self.updates = updates
        self.checkedCount = checkedCount
        self.appCount = appCount
    }

    /// Says how much was really checked, so silence never reads as "up to date".
    public var summary: String {
        let found = updates.values.filter(\.hasUpdate).count
        let result = found == 0 ? "No updates found" : "\(found) update\(found == 1 ? "" : "s") found"
        return "\(result). \(checkedCount) of \(appCount) apps could be checked."
    }
}
