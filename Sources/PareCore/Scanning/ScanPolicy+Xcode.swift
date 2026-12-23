import Foundation

// MARK: - Xcode build data and archives

extension ScanPolicy {

    /// Xcode's default locations below home. A custom DerivedData location set in Xcode is not read, so it is never cleaned.
    public static let xcodeDerivedDataPath = "Library/Developer/Xcode/DerivedData"
    public static let xcodeArchivesPath = "Library/Developer/Xcode/Archives"

    /// Xcode files archives as `<date>/<name>.xcarchive`; one more level covers folders people make.
    public static let xcodeArchiveMaxDepth = 3

    /// Xcode's own shared caches, with or without `.noindex`. People use that ending too, so it proves nothing.
    private static let xcodeSharedCacheNames: Set<String> = ["ModuleCache", "SDKStatCaches", "SymbolCache", "CompilationCache"]

    private static let xcodeArchiveSuffix = ".xcarchive"
    private static let xcodeDerivedDataComponents = xcodeDerivedDataPath.lowercased().split(separator: "/").map(String.init)
    private static let xcodeArchivesComponents = xcodeArchivesPath.lowercased().split(separator: "/").map(String.init)

    /// What a folder directly inside DerivedData holds, judged by its name.
    public enum DerivedDataFolder: Equatable, Sendable {
        case project(name: String)
        /// Shared by every project, e.g. `ModuleCache.noindex`.
        case sharedCache
        /// Not a name Xcode gives, so someone may have put it there.
        case unknown

        public init(folderName: String) {
            if let hash = folderName.range(of: "-[a-z]{28}$", options: .regularExpression), hash.lowerBound > folderName.startIndex {
                self = .project(name: String(folderName[..<hash.lowerBound]))
            } else {
                let suffix = ".noindex"
                let name = folderName.hasSuffix(suffix) ? String(folderName.dropLast(suffix.count)) : folderName
                self = xcodeSharedCacheNames.contains(name) ? .sharedCache : .unknown
            }
        }
    }

    /// True for DerivedData in `home` and everything inside it.
    public static func isXcodeDerivedData(
        _ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        lowercasedComponents(of: url, below: home)?.starts(with: xcodeDerivedDataComponents) == true
    }

    /// True for one `.xcarchive` in Xcode's Archives folder in `home`, never for its contents or a folder of archives.
    public static func isXcodeArchive(
        _ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        guard let relative = lowercasedComponents(of: url, below: home), relative.starts(with: xcodeArchivesComponents) else {
            return false
        }
        return relative.firstIndex(where: isXcodeArchiveName) == relative.count - 1
    }

    /// True at or under any home's Archives folder, for the gate that never trusts a `.safe` label there.
    public static func isInXcodeArchives(_ url: URL) -> Bool {
        containsRun(xcodeArchivesComponents, in: url.standardizedFileURL.pathComponents.map { $0.lowercased() })
    }

    static let xcodeArchiveNote = "May be your only copy of this build and its dSYMs"
    static let unknownDerivedDataNote = "May be your own folder, not Xcode's"
    static let refusedXcodeFolderReason = "Size only: Pare keeps folders with this name"

    /// Why an Xcode folder may be the user's only copy; nil for what Xcode can build again.
    public static func xcodeOnlyCopyNote(forPath path: String) -> String? {
        // The cheap check first: this runs for every finding of a scan.
        guard path.contains("/Xcode/") else { return nil }
        let url = URL(fileURLWithPath: path)
        if isInXcodeArchives(url) { return xcodeArchiveNote }
        return isInUnknownDerivedDataFolder(url) ? unknownDerivedDataNote : nil
    }

    /// True at or under a folder in any home's DerivedData whose name Xcode does not give.
    private static func isInUnknownDerivedDataFolder(_ url: URL) -> Bool {
        let components = url.standardizedFileURL.pathComponents
        let lowercased = components.map { $0.lowercased() }
        guard let start = lowercased.indices.first(where: { lowercased[$0...].starts(with: xcodeDerivedDataComponents) }) else {
            return false
        }
        let folder = start + xcodeDerivedDataComponents.count
        return folder < components.count && DerivedDataFolder(folderName: components[folder]) == .unknown
    }

    /// True for one folder directly in DerivedData, or one archive, in `home`. The place decides, because projects are
    /// named `LoginDemo` or `SessionKit`; the walk before a clean still looks for real user stores inside.
    public static func isCleanableXcodeFolder(
        _ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        guard !isNeverCleanPath(url), !isSearchIndexSensitivePath(url), !containsAppStateSensitiveMarker(url),
              (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return false }
        return isXcodeArchive(url, home: home) || (isXcodeDerivedData(url, home: home)
            && lowercasedComponents(of: url, below: home)?.count == xcodeDerivedDataComponents.count + 1)
    }

    /// False for names other cleanup gates claim: `CleanupEngine` always refuses those, so their row is size-only.
    public static func isOfferableXcodeFolder(
        _ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        let name = url.lastPathComponent
        return isCleanableXcodeFolder(url, home: home) && !hasUpgradeBackupSignal(name)
            && !isProjectDependencyDirectory(name) && !isVersionSiblingMember(url)
    }

    /// The DerivedData folder or archive that `path` is or lies in, so each one gets its own row.
    public static func xcodeRowPath(containing path: String) -> String? {
        // Cheap pre-check: this runs for every finding during folder rollup.
        guard path.contains("/Library/Developer/Xcode/") else { return nil }
        let components = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        guard let xcode = components.firstIndex(of: "Xcode"), xcode + 2 < components.count else { return nil }
        let row: Int?
        switch components[xcode + 1] {
        case "DerivedData": row = xcode + 2
        case "Archives": row = components.indices.dropFirst(xcode + 2).first { isXcodeArchiveName(components[$0]) }
        default: row = nil
        }
        return row.map { NSString.path(withComponents: Array(components[...$0])) }
    }

    private static func isXcodeArchiveName(_ name: String) -> Bool {
        name.lowercased().hasSuffix(xcodeArchiveSuffix)
    }
}
