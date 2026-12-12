import Foundation

// MARK: - Review-only site data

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
