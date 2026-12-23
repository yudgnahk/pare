import Foundation

/// Identifies non-Homebrew apps that have a matching cask and can be adopted
/// via `brew install --cask --adopt <token>`.
///
/// Fetches the full cask catalog from formulae.brew.sh with a 24-hour on-disk cache.
public actor MigrationAdvisor {

    private static let catalogURL = URL(string: "https://formulae.brew.sh/api/cask.json")!
    private static let cacheFilename = "brew_cask_catalog.json"
    private static let cacheTTL: TimeInterval = 86_400  // 24 hours

    /// Injected session — tests pass a `URLSession` whose configuration registers
    /// a stub `URLProtocol` so catalog fetches run without network access.
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Returns apps that can be migrated to Homebrew Cask management.
    /// - Parameter installedApps: All installed apps (from AppInventory).
    public func candidates(for installedApps: [InstalledApp]) async -> [MigrationCandidate] {
        guard BrewRunner.shared.isInstalled else { return [] }

        guard let catalog = await fetchCatalog() else { return [] }

        return Self.candidates(
            for: installedApps, catalog: catalog, installedTokens: HomebrewCaskroom.installedTokens(),
            installedArtifactPaths: HomebrewCaskroom.installedArtifactPaths(),
            exists: { FileManager.default.fileExists(atPath: $0) }
        )
    }

    static func candidates(
        for installedApps: [InstalledApp], catalog: [[String: Any]], installedTokens: Set<String>,
        installedArtifactPaths: Set<String>, exists: (String) -> Bool
    ) -> [MigrationCandidate] {
        let casks = AdoptableCasks(catalog: catalog)
        return installedApps.compactMap { app -> MigrationCandidate? in
            // An App Store app loses its receipt, and with it its updates, once Homebrew replaces the bundle.
            guard !app.isHomebrewManaged, !app.isSystemApp, !app.isMAS,
                  !HomebrewCaskroom.manages(
                      appName: app.name, path: app.path,
                      installedTokens: installedTokens, installedArtifactPaths: installedArtifactPaths
                  ),
                  let token = casks.token(for: app, exists: exists), !installedTokens.contains(token) else { return nil }
            return MigrationCandidate(caskToken: token, appName: app.name, bundleID: app.bundleID, currentPath: app.path)
        }
        .sorted { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
    }

    // MARK: - Catalog fetch + cache

    private func fetchCatalog() async -> [[String: Any]]? {
        if let cached = loadCachedCatalog() { return cached }

        guard let (data, _) = try? await session.data(from: Self.catalogURL),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return nil
        }

        saveCatalog(data)
        return parsed
    }

    private func cacheFileURL() -> URL {
        let support = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent(Self.cacheFilename)
    }

    private func loadCachedCatalog() -> [[String: Any]]? {
        let url = cacheFileURL()
        guard FileManager.default.fileExists(atPath: url.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attrs[.modificationDate] as? Date,
              Date().timeIntervalSince(modified) < Self.cacheTTL,
              let data = try? Data(contentsOf: url),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return nil
        }
        return parsed
    }

    private func saveCatalog(_ data: Data) {
        try? data.write(to: cacheFileURL(), options: .atomic)
    }
}
