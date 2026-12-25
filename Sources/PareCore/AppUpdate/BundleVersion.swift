import Foundation

/// The two versions an app bundle names in its Info.plist right now.
public struct BundleVersion: Sendable, Equatable {
    public let short: String
    public let build: String

    public init(short: String, build: String) {
        self.short = short
        self.build = build
    }

    /// Nil when the bundle is gone or its Info.plist can't be read.
    public static func read(appPath: String) -> BundleVersion? {
        let url = URL(fileURLWithPath: appPath).appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let short = (plist["CFBundleShortVersionString"] as? String) ?? ""
        return BundleVersion(short: short, build: (plist["CFBundleVersion"] as? String) ?? short)
    }
}

extension UpdatePlanItem {
    /// True when the bundle now holds the version its feed or the store offered, or a higher one.
    public func isUpdated(to installed: BundleVersion) -> Bool {
        guard let app, let own = app.updateInfo, own.hasUpdate else { return false }
        // A feed that names a build was compared with the build; the store and other feeds with the short version.
        let comparesBuild = own.channel == .sparkle && own.installedVersion == app.buildVersion && app.buildVersion != app.version
        let current = comparesBuild ? installed.build : installed.short
        return !current.isEmpty && !AppVersionOrder.isNewer(own.availableVersion, than: current)
    }
}
