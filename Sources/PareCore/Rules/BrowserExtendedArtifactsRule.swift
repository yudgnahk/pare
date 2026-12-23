import Foundation

/// Targets extended browser artifacts not covered by `BrowserCachesRule`:
///   - **Safe** (auto-cleanable): shader / GPU caches stored in Application Support
///     (GrShaderCache directories used by Chromium-based browsers).
///   - **Review**: service workers, WebSQL databases, IndexedDB stores, and local storage for Chrome, Edge,
///     Brave, Arc, and Opera, where the engine's path gate allows them. Session files are never offered.
///
/// Uses `customScan` so that findings can carry mixed risk levels and the rule can
/// skip browsers that are not installed without any traversal overhead.
public struct BrowserExtendedArtifactsRule: ScanRule {
    public let id = "browser-extended-artifacts"
    public let title = "Browser Extended Artifacts"
    public let reason = "Browser site storage or shader cache"
    public let category: ScanCategory = .browserCaches
    public let riskLevel: RiskLevel = .review  // most conservative; individual findings vary
    public let confidence: Double = 0.85

    public init() {}

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        let home = environment.homeDirectory
        var findings: [ScanFinding] = []

        // -- Shader / GPU / Code caches (.safe) — no age gate (regenerable) --
        // Cleanup admits these names only inside the same roots and profiles (`isChromiumProfileFolderPath`).
        let safeRoots: [(String, String)] = ScanPolicy.chromiumBrowserDataRoots.map {
            ("Library/Application Support/" + $0.relativePath, $0.name)
        }
        let safeSuffixes: [(String, String)] = [
            ("GrShaderCache", "GPU shader cache"),
            ("GraphiteDawnCache", "Graphite Dawn cache"),
            ("ShaderCache", "shader cache"),
        ]
        let safeProfileSuffixes: [(String, String)] = [
            ("GPUCache", "GPU cache"),
            ("Code Cache", "V8 code cache"),
            ("DawnWebGPUCache", "WebGPU cache"),
            ("DawnGraphiteCache", "Dawn Graphite cache"),
        ]

        for (rootRel, browser) in safeRoots {
            let root = home.appending(path: rootRel)
            for (suffix, label) in safeSuffixes {
                findings += artifactFindings(
                    at: root.appending(path: suffix),
                    reason: "\(browser) \(label) (regenerated automatically)",
                    riskLevel: .safe,
                    applyAgeGate: false,
                    sizeIndex: environment.sizeIndex
                )
            }
            // Multi-profile: Default, Profile 1, Guest Profile, …
            for profile in Self.chromiumProfileDirs(under: root) {
                let profileName = profile.lastPathComponent
                for (suffix, label) in safeProfileSuffixes {
                    findings += artifactFindings(
                        at: profile.appending(path: suffix),
                        reason: "\(browser) \(profileName) \(label)",
                        riskLevel: .safe,
                        applyAgeGate: false,
                        sizeIndex: environment.sizeIndex
                    )
                }
            }
        }

        // -- Service workers, WebSQL, IndexedDB, local storage (.review) --
        // Local Storage / IndexedDB can hold site state and auth tokens — never auto-clean.
        let reviewProfileSuffixes: [(String, String)] = [
            // Holds service worker registrations and offline data; deleting it drops web push subscriptions.
            ("Service Worker", "service worker scripts and offline data"),
            ("databases", "WebSQL databases"),
            ("IndexedDB", "IndexedDB"),
            ("Local Storage", "local storage (may include site logins)"),
        ]
        for (rootRel, browser) in safeRoots {
            let root = home.appending(path: rootRel)
            for profile in Self.chromiumProfileDirs(under: root) {
                let profileName = profile.lastPathComponent
                for (suffix, label) in reviewProfileSuffixes {
                    let folder = profile.appending(path: suffix)
                    // The engine takes site storage from the Default profile only; a row it always refuses is no offer.
                    guard ScanPolicy.isCleanupPersonaPath(folder) else { continue }
                    findings += artifactFindings(
                        at: folder,
                        reason: "\(browser) \(profileName) \(label)",
                        riskLevel: .review,
                        applyAgeGate: true,
                        sizeIndex: environment.sizeIndex
                    )
                }
            }
        }

        return findings
    }

    // MARK: Private

    /// Chromium profile directories (Default, Profile N, Guest Profile, System Profile).
    private static func chromiumProfileDirs(under root: URL) -> [URL] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return contents.filter { url in
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                return false
            }
            return ScanPolicy.isChromiumProfileName(url.lastPathComponent)
        }
    }

    private func artifactFindings(
        at url: URL,
        reason: String,
        riskLevel: RiskLevel,
        applyAgeGate: Bool,
        sizeIndex: DirectorySizeIndex
    ) -> [ScanFinding] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let size = sizeIndex.directorySize(url: url)
        guard size > 0 else { return [] }

        let resourceValues = try? url.resourceValues(forKeys: [.isDirectoryKey, .creationDateKey, .contentModificationDateKey])
        let lastUsed = resourceValues.flatMap(ScanPolicy.effectiveAgeDate)

        if applyAgeGate,
           let date = lastUsed,
           Date().timeIntervalSince(date) < ScanPolicy.defaultCacheMinAgeSeconds {
            return []
        }

        return [ScanFinding(
            category: category,
            riskLevel: riskLevel,
            reason: reason,
            path: url.path,
            sizeBytes: size,
            lastUsed: lastUsed,
            confidence: confidence
        )]
    }
}
