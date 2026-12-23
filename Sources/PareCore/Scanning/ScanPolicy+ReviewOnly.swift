import Darwin
import Foundation

// MARK: - Review-only site data and installed tools

extension ScanPolicy {

    /// Lowercased Chromium/Electron folder names that hold site data (service worker registrations, offline caches).
    public static let reviewOnlyComponentNames: Set<String> = ["service worker", "scriptcache", "cachestorage"]

    /// Lowercased top-level `Library/Caches` folders of test-browser downloads: slow to re-fetch, so never `.safe`.
    public static let reviewRequiredUserCacheFolderNames: Set<String> = [
        "ms-playwright", "ms-playwright-go", "cypress", "selenium",
    ]

    /// True when `url` is or sits inside a review-only folder, so a `.safe` label on it is never trusted.
    public static func requiresReview(_ url: URL) -> Bool {
        let components = url.standardizedFileURL.pathComponents.map { $0.lowercased() }
        return components.contains { reviewOnlyComponentNames.contains($0) }
            || isReviewRequiredUserCacheFolder(components: components)
            || holdsInstalledTools(url)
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
    private static func isMissingOrEmptyFolder(_ url: URL) -> Bool {
        var info = stat()
        if lstat(url.path, &info) != 0 && errno == ENOENT { return true }
        return (try? FileManager.default.contentsOfDirectory(atPath: url.path))?.isEmpty ?? false
    }

    /// True for `Library/Caches/<test-browser folder>` or anything inside it; a bare `cypress` elsewhere never matches.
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
