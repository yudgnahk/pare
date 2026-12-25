import Foundation

/// An uninstaller app the vendor shipped; Pare opens it only on a click.
public struct VendorUninstaller: Sendable, Equatable {
    public let url: URL
    /// The bundle's file name without `.app`.
    public let name: String

    public init(url: URL) {
        self.url = url
        name = url.deletingPathExtension().lastPathComponent
    }
}

/// Looks for the vendor's own uninstaller in a few named places; any doubt means none.
public struct VendorUninstallerFinder: Sendable {
    static let maxEntries = 2_000
    static let maxDepth = 3
    static let bundleFolders = ["Contents/Resources", "Contents/Helpers", "Contents/SharedSupport", "Contents/Library"]
    static let utilitiesFolderName = "Utilities"
    static let nameWords: Set<String> = ["uninstall", "uninstaller"]
    /// First two components many unrelated developers share.
    static let genericVendorPrefixes: Set<String> = [
        "com.apple", "com.github", "io.github", "com.gitlab", "io.gitlab", "com.example", "org.example",
        "com.electron", "org.electron", "com.company", "com.yourcompany", "com.mycompany",
    ]

    private let applicationFolders: [URL]
    private let reader: SystemItemReader

    public init(
        applicationFolders: [URL] = ScanEnvironment.defaultSystemApplicationDirectories
            + [FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications")],
        reader: SystemItemReader = .live
    ) {
        self.applicationFolders = applicationFolders
        self.reader = reader
    }

    /// The one candidate inside the app, else the one beside it; several candidates or a cut-off search give nil.
    public func find(for app: InstalledApp) -> VendorUninstaller? {
        guard let inside = candidatesInside(app) else { return nil }
        let found = inside.isEmpty ? candidatesBeside(app) : inside
        return found.count == 1 ? VendorUninstaller(url: URL(fileURLWithPath: found[0])) : nil
    }

    // MARK: - Inside the bundle

    /// Nil when the search hit its entry cap, so a second candidate can't be ruled out.
    private func candidatesInside(_ app: InstalledApp) -> [String]? {
        guard reader.kind(app.path) == .folder else { return [] }
        var budget = Self.maxEntries
        var found: [String] = []
        for folder in Self.bundleFolders {
            let path = (app.path as NSString).appendingPathComponent(folder)
            guard reader.isLinkFree(path, below: app.path), reader.kind(path) == .folder else { continue }
            guard walk(path, depth: 1, budget: &budget, found: &found) else { return nil }
        }
        return found
    }

    /// False when the budget ran out. Links are never entered, and neither is a candidate.
    private func walk(_ folder: String, depth: Int, budget: inout Int, found: inout [String]) -> Bool {
        for name in (reader.children(folder) ?? []).sorted() {
            budget -= 1
            guard budget >= 0 else { return false }
            let path = (folder as NSString).appendingPathComponent(name)
            guard reader.kind(path) == .folder else { continue }
            if Self.isCandidateName(name) {
                if isAppBundle(path) { found.append(path) }
                continue
            }
            if depth < Self.maxDepth, !walk(path, depth: depth + 1, budget: &budget, found: &found) { return false }
        }
        return true
    }

    // MARK: - Beside the app

    private func candidatesBeside(_ app: InstalledApp) -> [String] {
        guard let prefix = app.bundleID.flatMap(Self.vendorPrefix) else { return [] }
        let utilities = applicationFolders.map { $0.appending(path: Self.utilitiesFolderName).path }
        let folders = ([suiteFolder(of: app)].compactMap { $0 } + utilities).reduce(into: [String]()) {
            if !$0.contains($1) { $0.append($1) }
        }
        return folders.flatMap { folder -> [String] in
            guard reader.kind(folder) == .folder, let names = reader.children(folder), names.count <= Self.maxEntries else { return [] }
            let named = names.sorted().filter { Self.isCandidateName($0) && Self.sharesAWord($0, with: app.name) }
            return named.map { (folder as NSString).appendingPathComponent($0) }.filter { path in
                guard path != app.path, reader.kind(path) == .folder, isAppBundle(path) else { return false }
                let id = reader.infoPlist(ofBundleAt: path)?["CFBundleIdentifier"] as? String
                return id.flatMap(Self.vendorPrefix) == prefix
            }
        }
    }

    /// The app's own folder when that is a folder inside an applications folder, never the applications folder itself.
    private func suiteFolder(of app: InstalledApp) -> String? {
        let parent = URL(fileURLWithPath: app.path).deletingLastPathComponent()
        let isBelow = applicationFolders.contains {
            parent.path != $0.path && ScanPolicy.isEqualToOrDescendant(path: parent.path, rootPath: $0.path)
                && reader.isLinkFree(app.path, below: $0.path)
        }
        return isBelow ? parent.path : nil
    }

    // MARK: - Rules

    private func isAppBundle(_ path: String) -> Bool {
        reader.infoPlist(ofBundleAt: path) != nil
    }

    /// An `.app` whose name has `Uninstall` or `Uninstaller` as a whole word.
    static func isCandidateName(_ name: String) -> Bool {
        guard name.lowercased().hasSuffix(".app") else { return false }
        return !words(of: String(name.dropLast(".app".count))).isDisjoint(with: nameWords)
    }

    /// A vendor's uninstaller for another product, or for its whole suite, must not be offered for this app.
    static func sharesAWord(_ candidate: String, with appName: String) -> Bool {
        !words(of: String(candidate.dropLast(".app".count))).isDisjoint(with: words(of: appName).subtracting(nameWords))
    }

    private static func words(of name: String) -> Set<String> {
        Set(name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    /// The first two components of an ID with at least three; nil for a generic pair.
    static func vendorPrefix(_ bundleID: String) -> String? {
        let parts = bundleID.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        let prefix = parts.prefix(2).joined(separator: ".")
        return genericVendorPrefixes.contains(prefix) ? nil : prefix
    }
}
