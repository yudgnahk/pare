import Darwin
import Foundation

/// A link in a command folder that leads into an app that is no longer there.
public struct LeftoverCommand: Identifiable, Sendable, Equatable {
    public let name: String
    public let appName: String
    public let linkPath: String
    /// Where the last link of the chain leads.
    public let target: String

    public var id: String { linkPath }

    public init(name: String, appName: String, linkPath: String, target: String) {
        self.name = name
        self.appName = appName
        self.linkPath = linkPath
        self.target = target
    }
}

/// Finds commands that removed apps left behind; it only reads links and runs nothing.
public struct LeftoverCommandFinder: Sendable {
    private static let homebrewFolders: Set<String> = ["cellar", "caskroom"]
    /// A disk under `/Volumes` or `/Network` may only be unplugged.
    private static let otherRoots: Set<String> = ["volumes", "network", "system"]

    private let environment: ScanEnvironment
    private let isOnStartupDisk: @Sendable (String) -> Bool

    public init(
        environment: ScanEnvironment = .current(),
        isOnStartupDisk: @escaping @Sendable (String) -> Bool = { LeftoverCommandFinder.isOnStartupDisk($0) }
    ) {
        self.environment = environment
        self.isOnStartupDisk = isOnStartupDisk
    }

    public func find() -> [LeftoverCommand] {
        var seen: Set<String> = []
        return environment.commandLinkSources.commandDirectories
            .flatMap { directory -> [LeftoverCommand] in
                // `~/bin` can be a link to `~/.local/bin`.
                guard case .exists(let folder) = PathWalk.follow(directory.path).end, seen.insert(folder).inserted,
                      let listing = DirectoryListing.contents(of: URL(fileURLWithPath: folder)) else { return [] }
                return listing.entries.filter { $0.kind == .symbolicLink }
                    .compactMap { leftover(name: $0.name, link: directory.path + "/" + $0.name) }
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func leftover(name: String, link: String) -> LeftoverCommand? {
        let walk = PathWalk.follow(link)
        guard case .missing(let parent, let rest) = walk.end, !walk.passed.contains(where: Self.isHomebrew) else { return nil }
        let names = parent + rest
        // The outermost app must be what is missing, and the command must lie inside it.
        guard let app = names.firstIndex(where: { $0.lowercased().hasSuffix(".app") }),
              app >= parent.count, app < names.count - 1,
              let root = names.first, !Self.otherRoots.contains(root.lowercased()),
              isOnStartupDisk(PathWalk.path(parent)), !isInstalled(names[app]) else { return nil }
        return LeftoverCommand(
            name: name, appName: String(names[app].dropLast(4)), linkPath: link, target: PathWalk.path(names)
        )
    }

    /// An app that only moved to another application folder was not removed.
    private func isInstalled(_ bundleName: String) -> Bool {
        environment.applicationDirectories.contains {
            if case .missing = PathWalk.follow($0.path + "/" + bundleName).end { return false }
            return true
        }
    }

    private static func isHomebrew(_ path: String) -> Bool {
        path.split(separator: "/").contains { homebrewFolders.contains($0.lowercased()) }
    }

    /// The startup disk is two volumes: the sealed system and its data.
    public static func isOnStartupDisk(_ path: String) -> Bool {
        guard let device = device(of: path) else { return false }
        return ["/", "/System/Volumes/Data"].contains { Self.device(of: $0) == device }
    }

    private static func device(of path: String) -> dev_t? {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_dev : nil
    }
}
