import Foundation

// MARK: - Chromium browser profiles

extension ScanPolicy {

    /// Chromium-family data roots under `~/Library/Application Support` that `BrowserExtendedArtifactsRule` scans.
    public static let chromiumBrowserDataRoots: [(relativePath: String, name: String)] = [
        ("Google/Chrome", "Chrome"),
        ("Microsoft Edge", "Microsoft Edge"),
        ("BraveSoftware/Brave-Browser", "Brave"),
        ("Arc/User Data", "Arc"),
        ("com.operasoftware.Opera", "Opera"),
    ]

    /// Lowercased regenerable caches Chromium keeps directly in its data root.
    public static let chromiumRootCacheFolderNames: Set<String> = ["grshadercache", "graphitedawncache", "shadercache"]

    /// Lowercased caches and site data Chromium keeps directly in a profile folder.
    public static let chromiumProfileFolderNames: Set<String> = [
        "gpucache", "code cache", "dawnwebgpucache", "dawngraphitecache", "service worker",
    ]

    /// `Default`, `Guest Profile`, `System Profile` or `Profile <N>`, any case.
    public static func isChromiumProfileName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return ["default", "guest profile", "system profile"].contains(lower) || lower.hasPrefix("profile ")
    }

    private static let chromiumRootComponentRuns: [[String]] = chromiumBrowserDataRoots.map {
        ["library", "application support"] + $0.relativePath.lowercased().split(separator: "/").map(String.init)
    }

    /// Names a user folder may never sit under for the browser override: their contents are the user's, not a browser's.
    private static let chromiumForbiddenAncestorNames: Set<String> = ["documents", "desktop", "downloads", "library"]

    /// True when `url` is or sits in a Chromium cache folder directly inside a known browser root or one of its
    /// profiles, matched by whole components; a bare `GPUCache` or `Service Worker` anywhere else never counts.
    public static func isChromiumProfileFolderPath(_ url: URL) -> Bool {
        let components = url.standardizedFileURL.pathComponents.map { $0.lowercased() }
        return chromiumRootComponentRuns.contains { run in
            components.indices.contains { start in
                guard components.count > start + run.count,
                      components[start..<(start + run.count)].elementsEqual(run),
                      !components[..<start].contains(where: chromiumForbiddenAncestorNames.contains) else { return false }
                let next = start + run.count
                if chromiumRootCacheFolderNames.contains(components[next]) { return true }
                return isChromiumProfileName(components[next]) && components.count > next + 1
                    && chromiumProfileFolderNames.contains(components[next + 1])
            }
        }
    }
}
