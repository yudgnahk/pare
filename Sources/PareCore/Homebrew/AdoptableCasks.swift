import Foundation

/// Finds the one cask that installs a given app, from the catalogue at formulae.brew.sh.
struct AdoptableCasks {
    private struct Cask {
        let token: String
        let version: String
        /// Lowercased `vendor.company` prefixes of every bundle ID the cask names; empty when it names none.
        let vendors: Set<String>
        let quitIDs: Set<String>
        let appPaths: [String]
        let canBeAdopted: Bool

        /// `slack@beta`, `firefox@esr`, `1password@7`.
        var isVariant: Bool { token.contains("@") }
    }

    /// Keyed by the lowercased path the cask installs to: `--adopt` takes over that path and no other.
    private let casksByPath: [String: [Cask]]

    init(catalog: [[String: Any]]) {
        var casksByPath: [String: [Cask]] = [:]
        for cask in catalog.compactMap(Self.cask(from:)) {
            for path in Set(cask.appPaths.map { $0.lowercased() }) { casksByPath[path, default: []].append(cask) }
        }
        self.casksByPath = casksByPath
    }

    /// The cask to offer for `app`, or nil when none fits, or more than one does.
    func token(for app: InstalledApp, exists: (String) -> Bool) -> String? {
        let sameApp = casksByPath[app.path.lowercased()] ?? []
        let bundleID = app.bundleID?.lowercased()
        let plain = sameApp.filter { !$0.isVariant }
        // A bundle ID only narrows casks that install this very app; others list it just to quit it.
        let named = plain.filter { cask in bundleID.map(cask.quitIDs.contains) ?? false }
        let fitting = named.isEmpty ? plain.filter { Self.mayMake(bundleID, $0) } : named
        guard fitting.count == 1, let cask = fitting.first, cask.canBeAdopted, cask.appPaths.allSatisfy(exists) else { return nil }
        let isVariantCopy = !Self.matches(cask.version, app)
            && sameApp.contains { $0.isVariant && Self.matches($0.version, app) }
        return isVariantCopy ? nil : cask.token
    }

    /// True when a bundle ID in the cask is from the maker of this app.
    static func names(vendorOf bundleID: String?, in item: [String: Any]) -> Bool {
        guard let vendor = bundleID.flatMap(vendor(of:)), let cask = cask(from: item) else { return false }
        return cask.vendors.contains(vendor)
    }

    /// False when the cask names bundle IDs and all belong to another vendor: a different app with the same name.
    private static func mayMake(_ bundleID: String?, _ cask: Cask) -> Bool {
        guard let bundleID, !cask.vendors.isEmpty else { return true }
        return vendor(of: bundleID).map(cask.vendors.contains) ?? false
    }

    private static func matches(_ caskVersion: String, _ app: InstalledApp) -> Bool {
        AdoptVerdict.isSame(caskVersion: caskVersion, shortVersion: app.version, buildVersion: app.buildVersion)
    }

    // MARK: - Parsing

    private static func cask(from item: [String: Any]) -> Cask? {
        guard let token = item["token"] as? String, let artifacts = item["artifacts"] as? [[String: Any]] else { return nil }
        let apps = BrewCaskApps(artifacts: artifacts, receipt: nil)
        guard !apps.names.isEmpty else { return nil }
        let quitIDs = Set(artifacts.flatMap { strings(in: ($0["uninstall"] as? [[String: Any]] ?? []).compactMap { $0["quit"] }) })
        let leftovers = artifacts.flatMap { strings(in: $0["zap"] as Any) }.map { ($0 as NSString).lastPathComponent }
        return Cask(
            token: token,
            version: item["version"] as? String ?? "",
            vendors: Set((quitIDs + leftovers.filter(looksLikeBundleID)).compactMap(vendor(of:))),
            quitIDs: Set(quitIDs.map { $0.lowercased() }),
            appPaths: apps.paths.isEmpty ? apps.names.map { "/Applications/\($0)" } : apps.paths,
            canBeAdopted: item["disabled"] as? Bool != true && BrewCaskApps.installsOnlyApps(artifacts)
        )
    }

    private static func strings(in value: Any) -> [String] {
        switch value {
        case let text as String: return [text]
        case let list as [Any]: return list.flatMap(strings(in:))
        case let table as [String: Any]: return table.values.flatMap(strings(in:))
        default: return []
        }
    }

    /// `com.example.app.plist` or `group.com.example.app`, but not `My App.log`.
    private static func looksLikeBundleID(_ name: String) -> Bool {
        name.range(of: #"^(group\.)?[a-z]{2,6}\.[^.]+\."#, options: .regularExpression) != nil
    }

    private static func vendor(of bundleID: String) -> String? {
        var parts = bundleID.lowercased().split(separator: ".")
        if parts.first == "group" { parts.removeFirst() }
        return parts.count >= 2 ? parts.prefix(2).joined(separator: ".") : nil
    }
}
