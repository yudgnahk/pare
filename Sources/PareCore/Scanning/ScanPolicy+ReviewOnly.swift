import Darwin
import Foundation

// MARK: - Review-only site data and installed tools

extension ScanPolicy {

    /// Lowercased Chromium/Electron folder names that hold site data (service worker registrations, offline caches).
    public static let reviewOnlyComponentNames: Set<String> = ["service worker", "scriptcache", "cachestorage"]

    /// What a review-required `Library/Caches` folder holds.
    public enum ReviewRequiredCacheContent: Sendable {
        case testBrowsers, downloadedModels, installedPackages, savedData, localHistory, signedInProfiles

        /// `.advanced` when the folder always holds something the engine refuses to remove, so it is never offered.
        public var riskLevel: RiskLevel {
            switch self {
            case .testBrowsers, .downloadedModels, .installedPackages, .savedData: return .review
            case .localHistory, .signedInProfiles: return .advanced
            }
        }

        /// The scan row's text for the folder `name`.
        public func reason(folderName name: String) -> String {
            switch self {
            case .testBrowsers: return "Test browsers (\(name)); slow to re-download"
            case .downloadedModels: return "Downloaded AI models (\(name)); slow to re-download"
            case .installedPackages: return "Installed packages (\(name)); projects may link to them"
            case .savedData: return "Cache with saved data (\(name)); may not be rebuildable"
            case .localHistory: return "Size only: holds your IDEs' Local History (\(name))"
            case .signedInProfiles: return "Size only: holds signed-in browser profiles (\(name))"
            }
        }
    }

    /// Lowercased top-level `Library/Caches` folders the owner cannot simply rebuild, so never `.safe`.
    public static let reviewRequiredUserCacheFolders: [String: ReviewRequiredCacheContent] = [
        "ms-playwright": .testBrowsers,
        "ms-playwright-go": .testBrowsers,
        "cypress": .testBrowsers,
        "selenium": .testBrowsers,
        "llama.cpp": .downloadedModels,
        "buzz": .downloadedModels,
        // PDM and renv link project environments to the packages kept here.
        "pdm": .installedPackages,
        "org.r-project.r": .installedPackages,
        // `cs java --setup` points JAVA_HOME at the JDKs in here.
        "coursier": .installedPackages,
        // Deno KV and localStorage databases (`location_data`).
        "deno": .savedData,
        // The IDEs' Local History.
        "jetbrains": .localHistory,
        // Playwright MCP's signed-in browser profiles.
        "ms-playwright-mcp": .signedInProfiles,
    ]

    public static let reviewRequiredUserCacheFolderNames = Set(reviewRequiredUserCacheFolders.keys)

    /// True when `url` is or sits inside a review-only folder, so a `.safe` label on it is never trusted.
    public static func requiresReview(_ url: URL) -> Bool {
        let components = url.standardizedFileURL.pathComponents.map { $0.lowercased() }
        return components.contains { reviewOnlyComponentNames.contains($0) }
            || isReviewRequiredUserCacheFolder(components: components)
            || holdsInstalledTools(url)
            || isInXcodeArchives(url)
    }

    /// True for npx and `pnpm dlx` installs, and for pnpm's cache while it holds any: tools run from there, and some
    /// (an MCP memory server) keep the user's only copy of their data beside their own code.
    public static func holdsInstalledTools(_ url: URL) -> Bool {
        let components = url.standardizedFileURL.pathComponents.map { $0.lowercased() }
        if containsRun([".npm", "_npx"], in: components) || containsRun(pnpmCacheComponents + ["dlx"], in: components) {
            return true
        }
        return components.suffix(pnpmCacheComponents.count).elementsEqual(pnpmCacheComponents)
            && !isMissingOrEmptyFolder(url.appending(path: "dlx"))
    }

    private static let pnpmCacheComponents = ["library", "caches", "pnpm"]

    /// A folder that exists but cannot be listed counts as not empty.
    static func isMissingOrEmptyFolder(_ url: URL) -> Bool {
        var info = stat()
        if lstat(url.path, &info) != 0 && errno == ENOENT { return true }
        return (try? FileManager.default.contentsOfDirectory(atPath: url.path))?.isEmpty ?? false
    }

    /// True for `Library/Caches/<review-required folder>` or anything inside it; a bare `cypress` elsewhere never matches.
    public static func isReviewRequiredUserCacheFolder(_ url: URL) -> Bool {
        isReviewRequiredUserCacheFolder(components: url.standardizedFileURL.pathComponents.map { $0.lowercased() })
    }

    private static func isReviewRequiredUserCacheFolder(components: [String]) -> Bool {
        components.indices.dropFirst(2).contains { index in
            components[index - 2] == "library" && components[index - 1] == "caches"
                && reviewRequiredUserCacheFolderNames.contains(components[index])
        }
    }
}
