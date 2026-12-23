import Foundation

/// Carries known update-check results across app inventory refreshes so a
/// rescan does not wipe the "Updates only" list.
public enum UpdateInfoMerger {

    /// Update results captured from an existing app list, keyed by bundle ID
    /// with a path fallback for apps without one.
    public struct Snapshot: Sendable {
        public let byBundleID: [String: UpdateInfo]
        public let byPath: [String: UpdateInfo]
        private let versions: [String: [String]]

        public init(apps: [InstalledApp]) {
            byBundleID = Dictionary(
                apps.compactMap { app -> (String, UpdateInfo)? in
                    guard let id = app.bundleID, let info = app.updateInfo else { return nil }
                    return (id, info)
                },
                uniquingKeysWith: { first, _ in first }
            )
            versions = Dictionary(apps.map { ($0.path, [$0.version, $0.buildVersion]) }, uniquingKeysWith: { first, _ in first })
            byPath = Dictionary(
                apps.compactMap { app -> (String, UpdateInfo)? in
                    guard let info = app.updateInfo else { return nil }
                    return (app.path, info)
                },
                uniquingKeysWith: { first, _ in first }
            )
        }

        public var isEmpty: Bool {
            byBundleID.isEmpty && byPath.isEmpty
        }

        /// True when the app at this path was replaced by another version, so the old answer no longer fits.
        fileprivate func isOutdated(for app: InstalledApp) -> Bool {
            versions[app.path].map { $0 != [app.version, app.buildVersion] } ?? false
        }
    }

    /// Re-applies snapshotted update info onto freshly scanned apps that are still the same version.
    public static func merge(scanned: [InstalledApp], previous: Snapshot) -> [InstalledApp] {
        scanned.map { app in
            guard !previous.isOutdated(for: app) else { return app }
            var merged = app
            // Path first: two copies share a bundle ID but not a version.
            if let info = previous.byPath[app.path] {
                merged.updateInfo = info
            } else if let id = app.bundleID, let info = previous.byBundleID[id] {
                merged.updateInfo = info
            }
            return merged
        }
    }
}
