import Foundation

/// Where one browser keeps its disk caches and profiles, and how to tell that it is running.
public struct BrowserStore: Sendable, Equatable {
    /// How a cache root is divided into folders that can go on their own.
    public enum CacheLayout: Sendable, Equatable {
        /// `<root>/<profile>/<cache>`, plus known caches directly in the root (Opera).
        case chromium
        /// `<root>/Profiles/<profile>/<cache>`.
        case firefox
        case single
    }

    public let name: String
    public let bundleIdentifiers: [String]
    /// Home-relative; nil when `UserCachesRule` or nothing reports this browser's disk cache.
    public let cacheRoot: String?
    public let layout: CacheLayout
    /// Home-relative profile and settings folder.
    public let dataRoot: String
    /// Home-relative caches that are never reported as browser caches, but are kept while the browser runs.
    public var guardedCacheRoots: [String] = []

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
                     layout: .chromium, dataRoot: "Library/Application Support/Arc",
                     guardedCacheRoots: ["Library/Caches/Arc", "Library/Caches/company.thebrowser.Browser"]),
        BrowserStore(name: "Vivaldi", bundleIdentifiers: ["com.vivaldi.Vivaldi"], cacheRoot: nil,
                     layout: .chromium, dataRoot: "Library/Application Support/Vivaldi",
                     guardedCacheRoots: ["Library/Caches/Vivaldi", "Library/Caches/com.vivaldi.Vivaldi"]),
        BrowserStore(name: "Chromium", bundleIdentifiers: ["org.chromium.Chromium"], cacheRoot: nil,
                     layout: .chromium, dataRoot: "Library/Application Support/Chromium",
                     guardedCacheRoots: ["Library/Caches/Chromium", "Library/Caches/org.chromium.Chromium"]),
        BrowserStore(name: "Opera GX", bundleIdentifiers: ["com.operasoftware.OperaGX"], cacheRoot: nil,
                     layout: .chromium, dataRoot: "Library/Application Support/com.operasoftware.OperaGX",
                     guardedCacheRoots: ["Library/Caches/com.operasoftware.OperaGX"]),
    ]

    /// Lowercased caches Chromium keeps in a profile's cache folder or directly in its cache root. Known names only: a
    /// profile that shares the folder with its cache has `Local Storage` there too.
    static let chromiumDiskCacheNames: Set<String> = ["cache", "code cache", "gpucache", "media cache", "image_cache"]

    /// The names above that hold only what Chromium fetches or compiles again; listed one by one, never derived.
    static let safeChromiumDiskCacheNames: Set<String> = ["cache", "code cache", "gpucache", "media cache"]

    private struct StoreComponents {
        let store: BrowserStore
        let cache: [String]?
        /// Every folder kept while the browser runs.
        let guarded: [[String]]
    }

    private static let browserStoreComponents: [StoreComponents] = browserStores.map { store in
        let cache = store.cacheRoot.map(lowercasedPathComponents)
        let guarded = ([store.dataRoot] + store.guardedCacheRoots).map(lowercasedPathComponents)
        return StoreComponents(store: store, cache: cache, guarded: guarded + (cache.map { [$0] } ?? []))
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
            entry.guarded.contains { relative.starts(with: $0) }
        }?.store
    }

    /// Folders only a browser in use has files open in. Not the whole data folder: helpers in there, such as crash
    /// handlers and Safari's sync agents, may never quit.
    static func browserProfileFolders(of store: BrowserStore, home: URL) -> [URL] {
        let data = home.appending(path: store.dataRoot)
        switch store.layout {
        case .single: return []
        case .firefox: return [data.appending(path: "Profiles")]
        case .chromium:
            // Arc keeps its profiles one level down.
            return [data, data.appending(path: "User Data")].compactMap(DirectoryListing.contents(of:)).flatMap { listing in
                listing.entries.filter { $0.kind == .directory && isChromiumProfileName($0.name) }.map(listing.url(of:))
            }
        }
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

    /// True only for the cache folder itself, in a Chromium browser's cache root or one of its profiles under `home`:
    /// the one place a disk cache finding may be `.safe`.
    public static func isSafeChromiumDiskCache(
        _ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        guard let relative = lowercasedComponents(of: url, below: home), !requiresReview(url) else { return false }
        return browserStoreComponents.contains { entry in
            guard entry.store.layout == .chromium, let root = entry.cache, relative.starts(with: root) else { return false }
            let belowRoot = Array(relative.dropFirst(root.count))
            switch belowRoot.count {
            case 1: return safeChromiumDiskCacheNames.contains(belowRoot[0])
            case 2: return isChromiumProfileName(belowRoot[0]) && safeChromiumDiskCacheNames.contains(belowRoot[1])
            default: return false
            }
        }
    }

    private static func isCacheFolder(_ belowRoot: [String], layout: BrowserStore.CacheLayout) -> Bool {
        switch layout {
        case .single: return true
        case .firefox: return belowRoot.count >= 3 && belowRoot[0] == "profiles"
        case .chromium:
            guard let first = belowRoot.first else { return false }
            return chromiumDiskCacheNames.contains(first)
                || (belowRoot.count >= 2 && isChromiumProfileName(first) && chromiumDiskCacheNames.contains(belowRoot[1]))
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
