import Foundation

/// Lists installed apps from the standard folders, plus those Spotlight finds elsewhere (e.g. Setapp).
public actor AppInventory {

    public init() {}

    /// Returns all installed apps. `measuresSizes: false` leaves every size at 0: walking each bundle can keep every core
    /// busy for a minute on a Mac with several Xcodes.
    public func scan(measuresSizes: Bool = true) async -> [InstalledApp] {
        let locations: [URL] = Self.standardLocations()
        var apps: [InstalledApp] = []

        // Concurrent per-location scans
        await withTaskGroup(of: [InstalledApp].self) { group in
            for dir in locations {
                group.addTask {
                    Self.discoverApps(in: dir)
                }
            }
            for await batch in group {
                apps.append(contentsOf: batch)
            }
        }

        // Supplement with metadata-indexed apps (Setapp, etc.)
        let metadataApps = await Self.discoverViaSpotlight()
        let knownPaths = Set(apps.map { $0.path })
        for app in metadataApps
        where !knownPaths.contains(app.path)
            && ScanPolicy.isInstalledAppLocation(URL(fileURLWithPath: app.path)) {
            apps.append(app)
        }
        let shown = AppFolderWalk.withoutLinksToListedApps(apps.map(\.path))
        apps = apps.filter { shown.contains($0.path) }

        // Mark Homebrew-managed apps using Caskroom receipts (cheap).
        let caskTokens = HomebrewCaskroom.installedTokens()
        let caskArtifacts = HomebrewCaskroom.installedArtifactPaths()
        for i in apps.indices {
            if HomebrewCaskroom.manages(
                appName: apps[i].name,
                path: apps[i].path,
                installedTokens: caskTokens,
                installedArtifactPaths: caskArtifacts
            ) {
                apps[i].isHomebrewManaged = true
            }
        }

        let sized = measuresSizes ? await Self.measured(apps) : apps
        return sized.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Private

    /// Expensive disk walk, one task per app.
    private static func measured(_ apps: [InstalledApp]) async -> [InstalledApp] {
        await withTaskGroup(of: InstalledApp.self) { group in
            for app in apps {
                group.addTask {
                    var mutable = app
                    if mutable.sizeBytes == 0 {
                        mutable.sizeBytes = FileSystemUtils.directorySize(url: URL(fileURLWithPath: app.path))
                    }
                    return mutable
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
    }

    private static func standardLocations() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            home.appendingPathComponent("Applications")
        ]
    }

    static func discoverApps(in directory: URL) -> [InstalledApp] {
        AppFolderWalk.appBundles(in: directory).compactMap { makeApp(from: $0, isSystem: ScanPolicy.isSystemApp(directory)) }
    }

    static func makeApp(from url: URL, isSystem: Bool) -> InstalledApp? {
        let plistURL = url.appendingPathComponent("Contents/Info.plist")
        guard let plist = NSDictionary(contentsOf: plistURL) else { return nil }

        let bundleID = plist["CFBundleIdentifier"] as? String
        let name = AppDisplayName.pick(
            [plist["CFBundleDisplayName"] as? String, plist["CFBundleName"] as? String],
            fileName: url.deletingPathExtension().lastPathComponent, bundleID: bundleID
        )
        let version = (plist["CFBundleShortVersionString"] as? String) ?? ""
        let buildVersion = (plist["CFBundleVersion"] as? String) ?? version

        let resourceKeys: Set<URLResourceKey> = [.creationDateKey]
        let resourceValues = try? url.resourceValues(forKeys: resourceKeys)
        let installDate = resourceValues?.creationDate

        let isMAS = FileManager.default.fileExists(
            atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path
        )

        let lastUsed = Self.lastUsedDate(for: url)

        return InstalledApp(
            name: name,
            bundleID: bundleID,
            version: version,
            buildVersion: buildVersion,
            path: url.path,
            sizeBytes: 0,  // filled in later
            installDate: installDate,
            lastUsed: lastUsed,
            isMAS: isMAS,
            isSystemApp: isSystem || ScanPolicy.isSystemApp(url)
                // `/Applications/Safari.app` is a link into the system volume.
                || ScanPolicy.isSystemApp(url.resolvingSymlinksInPath()),
            bundleNames: AppIdentity.read(url).names
        )
    }

    private static func lastUsedDate(for url: URL) -> Date? {
        let item = NSMetadataItem(url: url)
        return item?.value(forAttribute: kMDItemLastUsedDate as String) as? Date
    }

    // MARK: - Spotlight

    /// Maximum time to wait for Spotlight before going on without it.
    private static let spotlightTimeoutSeconds: TimeInterval = 5

    /// Finds apps outside the standard folders (Setapp, …).
    private static func discoverViaSpotlight() async -> [InstalledApp] {
        apps(fromSpotlight: await SpotlightQuery.run(
            matching: { NSPredicate(format: "kMDItemContentType == 'com.apple.application-bundle'") },
            scope: NSMetadataQueryLocalComputerScope,
            timeoutSeconds: spotlightTimeoutSeconds
        ))
    }

    /// Nothing from a search that timed out: which apps a cut-short list misses would change from one scan to the next.
    static func apps(fromSpotlight result: SpotlightSearchResult) -> [InstalledApp] {
        guard !result.timedOut else { return [] }
        // The standard folders are scanned on their own.
        let standardPrefixes = standardLocations().map { $0.path + "/" }
        return result.urls
            .filter { url in !standardPrefixes.contains { url.path.hasPrefix($0) } }
            .compactMap { makeApp(from: $0, isSystem: false) }
    }
}
