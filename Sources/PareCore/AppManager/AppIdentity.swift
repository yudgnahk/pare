import CoreServices
import Foundation

/// Every name an installed app goes by, with its bundle ID.
public struct AppIdentity: Sendable, Equatable {
    public let path: String
    public let bundleID: String?
    public let names: [String]

    public init(path: String, bundleID: String?, names: [String]) {
        self.path = path
        self.bundleID = bundleID
        self.names = names
    }

    /// Reads `Info.plist`; a bundle without a readable one still has its file name.
    public static func read(_ app: URL) -> AppIdentity {
        let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        let plist = data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] } ?? [:]
        var seen: Set<String> = []
        let names = [
            plist["CFBundleName"] as? String,
            plist["CFBundleDisplayName"] as? String,
            app.deletingPathExtension().lastPathComponent,
        ].compactMap { $0 }.filter { !$0.isEmpty && seen.insert($0).inserted }
        return AppIdentity(path: app.path, bundleID: plist["CFBundleIdentifier"] as? String, names: names)
    }
}

/// Lists installed apps by name; nil when the list cannot be trusted to be complete.
public protocol AppIdentityListing: Sendable {
    func installedApps() -> [AppIdentity]?
}

/// App folders plus Spotlight, which also knows apps on other volumes.
public struct SystemAppIdentities: AppIdentityListing {
    static let spotlightQuery = "kMDItemContentType == 'com.apple.application-bundle'"

    private let roots: [URL]
    private let indexedAppPaths: @Sendable () -> [String]?

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemRoots: [URL] = [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications")],
        indexedAppPaths: (@Sendable () -> [String]?)? = nil
    ) {
        self.roots = systemRoots + [home.appendingPathComponent("Applications")]
        self.indexedAppPaths = indexedAppPaths ?? { Self.spotlightAppPaths() }
    }

    public func installedApps() -> [AppIdentity]? {
        guard let indexed = indexedAppPaths(), !indexed.isEmpty else { return nil }
        var paths: Set<String> = []
        for root in roots where FileManager.default.fileExists(atPath: root.path) {
            guard let found = Self.appPaths(in: root) else { return nil }
            paths.formUnion(found)
        }
        // An app Spotlight doesn't know means its index is unfinished or restricted; it never lists hidden apps.
        let expected = paths.filter {
            !$0.hasPrefix("/System/") && !$0.contains("/.") && !ScanPolicy.isSymbolicLink(atPath: $0)
        }
        guard expected.isSubset(of: Set(indexed)) else { return nil }
        // A removed app waits in the Trash and claims nothing.
        paths.formUnion(indexed.filter { !AppUninstaller.isInTrash($0) && FileManager.default.fileExists(atPath: $0) })
        return paths.sorted().map { AppIdentity.read(URL(fileURLWithPath: $0)) }
    }

    /// Apps in `root` and one folder down, e.g. `/Applications/Utilities`; nil when `root` is unreadable.
    private static func appPaths(in root: URL) -> [String]? {
        guard let top = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        var paths: [String] = []
        for url in top {
            if url.pathExtension == "app" { paths.append(url.path); continue }
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != false else { continue }
            guard let nested = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else {
                return nil
            }
            paths += nested.filter { $0.pathExtension == "app" }.map(\.path)
        }
        return paths
    }

    /// Nil when Spotlight cannot answer; synchronous, so call it off the main thread.
    static func spotlightAppPaths() -> [String]? {
        guard let query = MDQueryCreate(kCFAllocatorDefault, spotlightQuery as CFString, nil, nil),
              MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return nil }
        return (0..<MDQueryGetResultCount(query)).compactMap { index in
            guard let pointer = MDQueryGetResultAtIndex(query, index) else { return nil }
            let item = Unmanaged<MDItem>.fromOpaque(pointer).takeUnretainedValue()
            return MDItemCopyAttribute(item, kMDItemPath) as? String
        }
    }
}
