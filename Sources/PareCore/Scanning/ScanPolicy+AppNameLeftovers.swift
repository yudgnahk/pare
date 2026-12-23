import Foundation

/// A Library entry an app may own by name, which is weaker evidence than its bundle ID.
struct AppNameLeftoverCandidate: Sendable, Equatable {
    let folder: String
    let entry: String
    /// The app name `entry` was built from.
    let name: String
    let category: AppLeftoverCategory
}

// MARK: - Leftovers matched by app name

extension ScanPolicy {

    static let updaterCacheSuffix = "-updater"
    static let updateInstallerCacheSuffix = ".ShipIt"
    static let minimumLeftoverNameLength = 3

    /// Vendors whose apps share folders; compared with the first word of a name and the vendor part of a bundle ID.
    static let appSuiteVendors: Set<String> = [
        "adobe", "apple", "autodesk", "blackmagic", "blackmagic-design", "brave", "bravesoftware", "google", "jetbrains",
        "microsoft", "mozilla",
    ]

    /// Names that many apps, or macOS itself, use for a Library folder. Lowercased letters and digits only.
    static let genericLeftoverNames: Set<String> = [
        // Words that name no single app
        "agent", "app", "application", "applications", "backup", "backups", "browser", "cache", "caches", "client",
        "code", "common", "data", "default", "desktop", "dev", "editor", "electron", "games", "helper", "installer",
        "java", "launcher", "library", "logs", "manager", "mono", "node", "player", "plugins", "preferences", "python",
        "ruby", "server", "service", "settings", "shared", "shipit", "studio", "support", "temp", "terminal", "tmp",
        "tools", "unity", "updater", "user",
        // Folders macOS owns
        "accessibility", "accounts", "addressbook", "animoji", "appstore", "audio", "automator", "baseband", "books",
        "calendar", "calendars", "callhistorydb", "callhistorytransactions", "clouddocs", "cloudkit", "colorsync",
        "contacts", "coreparsec", "coresimulator", "crashreporter", "diagnosticreports", "dictionaries",
        "differentialprivacy", "discrecording", "diskimages", "dock", "facetime", "familycircle", "fileprovider",
        "finder", "fonts", "geoservices", "homebrew", "icloud", "icons", "itunes", "keychains", "knowledge", "mail",
        "maps", "messages", "metadata", "mobiledevice", "mobilesync", "music", "networkserviceproxy", "news", "notes",
        "passkit", "photos", "podcasts", "preview", "quicklook", "quicktime", "reminders", "safari", "screensavers",
        "scripteditor", "shortcuts", "siri", "spotlight", "stocks", "syncservices", "systemextensions", "systempreferences",
        "systemsettings", "temporaryitems", "tv", "videosubscriptionsd", "wallpaper", "weather", "xcode",
    ]

    /// Case, spaces and punctuation differ between an app's name and its folders, so claims compare letters and digits only.
    static func comparableAppName(_ name: String) -> String {
        String(String.UnicodeScalarView(name.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains)))
    }

    /// True for a name that can identify one app's folder: a plain path component, not generic, not from a shared suite.
    static func isUsableLeftoverName(_ name: String, bundleID: String) -> Bool {
        let comparable = comparableAppName(name)
        guard comparable.count >= minimumLeftoverNameLength, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
              name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return false }
        let firstWord = nameWords(name).first ?? ""
        let vendor = bundleIDLabels(bundleID).dropFirst().first ?? ""
        return !genericLeftoverNames.contains(comparable) && !appSuiteVendors.contains(comparable)
            && !appSuiteVendors.contains(firstWord) && !appSuiteVendors.contains(vendor)
            && !KnownOwners.devTools.contains { comparableAppName($0.name) == comparable }
    }

    private static func nameWords(_ name: String) -> [String] {
        name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// True when another app has this name, one that starts with the same words ("Foo Beta" for "Foo"), or a bundle ID
    /// with it as vendor or product part.
    static func isLeftoverName(_ name: String, claimedByAnyOf others: [AppIdentity]) -> Bool {
        let comparable = comparableAppName(name)
        let words = nameWords(name)
        return others.contains { other in
            let parts = other.names + bundleIDLabels(other.bundleID ?? "").dropFirst()
            return parts.contains { comparableAppName($0) == comparable || nameWords($0).starts(with: words) }
                || comparableAppName(other.bundleID ?? "") == comparable
        }
    }

    /// Every entry `identity`'s usable names could own; the caller still checks other apps' claims.
    static func nameLeftoverCandidates(for identity: AppIdentity, bundleID: String) -> [AppNameLeftoverCandidate] {
        identity.names.filter { isUsableLeftoverName($0, bundleID: bundleID) }.flatMap { name in
            [
                AppNameLeftoverCandidate(folder: "Application Support", entry: name, name: name, category: .support),
                AppNameLeftoverCandidate(folder: "Caches", entry: name, name: name, category: .caches),
                AppNameLeftoverCandidate(folder: "Logs", entry: name, name: name, category: .logs),
            ] + updaterCacheSpellings(of: name).map {
                AppNameLeftoverCandidate(folder: "Caches", entry: $0 + updaterCacheSuffix, name: name, category: .caches)
            }
        }
    }

    /// True for an entry named after `bundleID` itself, including its update installer's cache.
    static func isBundleIDLeftoverEntry(_ entry: String, bundleID: String) -> Bool {
        [bundleID, bundleID + updateInstallerCacheSuffix].contains { $0.caseInsensitiveCompare(entry) == .orderedSame }
    }

    /// Updaters use the app's package name, usually the lowercased name with hyphens.
    private static func updaterCacheSpellings(of name: String) -> [String] {
        let lowered = name.lowercased()
        return Array(Set([name, lowered, lowered.replacingOccurrences(of: " ", with: "-")])).sorted()
    }

    private static func bundleIDLabels(_ bundleID: String) -> [String] {
        bundleID.lowercased().split(separator: ".").map(String.init)
    }
}
