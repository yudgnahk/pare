import Foundation

/// Where one browser keeps its disk caches and profiles, and how to tell that it is running.
public struct BrowserStore: Sendable, Equatable {
    /// How a cache root is divided into folders that can go on their own.
    public enum CacheLayout: Sendable, Equatable {
        /// `<root>/<profile>/<cache>`, plus known caches directly in the root (Opera).
        case chromium
        /// `<root>/Profiles/<profile>/<cache>`.
        case firefox
        /// The root is one cache.
        case single
    }

    public let name: String
    public let bundleIdentifiers: [String]
    /// Home-relative; nil when `UserCachesRule` or nothing reports this browser's disk cache.
    public let cacheRoot: String?
    public let layout: CacheLayout
    /// Home-relative profile and settings folder.
    public let dataRoot: String

    /// The in-use holder text while the browser runs; it reads after "Skipped: in use by".
    public var openHolder: String { "\(name); quit \(name) first" }
}

// MARK: - Browser disk caches

extension ScanPolicy {

    public static let browserStores: [BrowserStore] = [
        BrowserStore(name: "Chrome", bundleIdentifiers: ["com.google.Chrome"], cacheRoot: "Library/Caches/Google/Chrome",
                     layout: .chromium, dataRoot: "Library/Application Support/Google/Chrome"),
        BrowserStore(name: "Safari", bundleIdentifiers: ["com.apple.Safari"], cacheRoot: "Library/Caches/com.apple.Safari",
                     layout: .single, dataRoot: "Library/Safari"),
        // Every Firefox channel shares these folders.
        BrowserStore(name: "Firefox",
                     bundleIdentifiers: ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly"],
                     cacheRoot: "Library/Caches/Firefox", layout: .firefox, dataRoot: "Library/Application Support/Firefox"),
        BrowserStore(name: "Brave", bundleIdentifiers: ["com.brave.Browser"],
                     cacheRoot: "Library/Caches/BraveSoftware/Brave-Browser", layout: .chromium,
                     dataRoot: "Library/Application Support/BraveSoftware/Brave-Browser"),
        BrowserStore(name: "Brave Beta", bundleIdentifiers: ["com.brave.Browser.beta"],
                     cacheRoot: "Library/Caches/BraveSoftware/Brave-Browser-Beta", layout: .chromium,
                     dataRoot: "Library/Application Support/BraveSoftware/Brave-Browser-Beta"),
        BrowserStore(name: "Brave Nightly", bundleIdentifiers: ["com.brave.Browser.nightly"],
                     cacheRoot: "Library/Caches/BraveSoftware/Brave-Browser-Nightly", layout: .chromium,
                     dataRoot: "Library/Application Support/BraveSoftware/Brave-Browser-Nightly"),
        BrowserStore(name: "Microsoft Edge", bundleIdentifiers: ["com.microsoft.edgemac"],
                     cacheRoot: "Library/Caches/Microsoft Edge", layout: .chromium,
                     dataRoot: "Library/Application Support/Microsoft Edge"),
        BrowserStore(name: "Opera", bundleIdentifiers: ["com.operasoftware.Opera"],
                     cacheRoot: "Library/Caches/com.operasoftware.Opera", layout: .chromium,
                     dataRoot: "Library/Application Support/com.operasoftware.Opera"),
        BrowserStore(name: "Arc", bundleIdentifiers: ["company.thebrowser.Browser"], cacheRoot: nil,
                     layout: .chromium, dataRoot: "Library/Application Support/Arc"),
    ]

    /// Lowercased caches a Chromium browser can keep directly in its cache root, outside any profile.
    static let chromiumRootDiskCacheNames: Set<String> = ["cache", "code cache", "gpucache", "media cache", "image_cache"]

    private struct StoreComponents {
        let store: BrowserStore
        let cache: [String]?
        let data: [String]
    }

    private static let browserStoreComponents: [StoreComponents] = browserStores.map { store in
        StoreComponents(store: store, cache: store.cacheRoot.map(lowercasedPathComponents),
                        data: lowercasedPathComponents(store.dataRoot))
    }

    private static func lowercasedPathComponents(_ path: String) -> [String] {
        path.lowercased().split(separator: "/").map(String.init)
    }

    /// The browser whose cache or profile folder is or holds `url`.
    public static func browserStore(
        owning url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> BrowserStore? {
        guard let relative = lowercasedComponents(of: url, below: home) else { return nil }
        return browserStoreComponents.first { entry in
            relative.starts(with: entry.data) || entry.cache.map { relative.starts(with: $0) } == true
        }?.store
    }

    /// True at or under one disk cache folder in `home`; never for a browser's cache root or a profile folder that holds several.
    public static func isBrowserDiskCache(
        _ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        guard let relative = lowercasedComponents(of: url, below: home) else { return false }
        return browserStoreComponents.contains { entry in
            guard let root = entry.cache, relative.starts(with: root) else { return false }
            return isCacheFolder(Array(relative.dropFirst(root.count)), layout: entry.store.layout)
        }
    }

    private static func isCacheFolder(_ belowRoot: [String], layout: BrowserStore.CacheLayout) -> Bool {
        switch layout {
        case .single: return true
        case .firefox: return belowRoot.count >= 3 && belowRoot[0] == "profiles"
        case .chromium:
            guard let first = belowRoot.first else { return false }
            return chromiumRootDiskCacheNames.contains(first) || (belowRoot.count >= 2 && isChromiumProfileName(first))
        }
    }

    /// Browser caches that are rewritten all the time and rebuilt on demand: disk caches and Chromium's shader and code
    /// caches. They have no age gate, in the rules or at cleanup; site data such as `Service Worker` keeps its gate.
    public static func isRebuildableBrowserCache(
        _ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        if isBrowserDiskCache(url, home: home) { return true }
        guard let relative = lowercasedComponents(of: url, below: home),
              relative.starts(with: ["library", "application support"]) else { return false }
        return isChromiumProfileFolderPath(url) && !requiresReview(url)
    }
}
