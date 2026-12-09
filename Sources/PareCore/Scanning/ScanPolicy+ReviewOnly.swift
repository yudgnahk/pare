import Foundation

// MARK: - Review-only site data

extension ScanPolicy {

    /// Lowercased Chromium/Electron folder names that hold site data (service worker registrations, offline caches).
    public static let reviewOnlyComponentNames: Set<String> = ["service worker", "scriptcache", "cachestorage"]

    /// True when `url` is or sits inside a review-only folder, so a `.safe` label on it is never trusted.
    public static func requiresReview(_ url: URL) -> Bool {
        url.standardizedFileURL.pathComponents.contains { reviewOnlyComponentNames.contains($0.lowercased()) }
    }
}
