import Foundation

/// What a scan could not read, in names a user knows; system temp folders are only counted.
public struct UnreadablePlaces: Sendable, Equatable {
    /// One name per place, the one that hides the most first.
    public let names: [String]
    /// Private temp folders of macOS services, which nobody can open up.
    public let systemTemporaryCount: Int

    public static let none = UnreadablePlaces(names: [], systemTemporaryCount: 0)
    public static let maxNamed = 3

    private struct Place {
        let name: String
        let folders: [String]

        /// Whole components: `Brave-Browser-Beta` is not inside `Brave-Browser`.
        func covers(_ relative: [String]) -> Bool {
            folders.contains { relative.starts(with: $0.split(separator: "/").map(String.init)) }
        }
    }

    private static let userFolders = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"]
    private static let systemTemporaryRoots = [["/", "private", "var", "folders"], ["/", "var", "folders"]]
    private static let libraryComponent = "Library"

    /// Home-relative, in the order they are named: browsers, the user's folders, backups, then other apps.
    private static let places: [Place] =
        ScanPolicy.browserStores.map { store in
            Place(name: store.name, folders: [store.dataRoot] + [store.cacheRoot].compactMap { $0 } + store.guardedCacheRoots)
        }
        + userFolders.map { Place(name: $0, folders: [$0]) }
        + [
            Place(name: "device backups", folders: ["Library/Application Support/MobileSync"]),
            Place(name: "the Trash", folders: [".Trash"]),
            Place(name: "Mail", folders: ["Library/Mail"]),
            Place(name: "Messages", folders: ["Library/Messages"]),
            Place(name: "Docker", folders: ["Library/Containers/com.docker.docker", "Library/Group Containers/group.com.docker"]),
            Place(name: "other apps' files", folders: ["Library/Containers", "Library/Group Containers"]),
        ]

    public init(names: [String], systemTemporaryCount: Int) {
        self.names = names
        self.systemTemporaryCount = systemTemporaryCount
    }

    public init(paths: [String], home: URL) {
        let homeComponents = Self.components(home.path)
        var ranked: [Int: String] = [:]
        var others: [String] = []
        var temporary = 0
        for path in paths {
            let components = Self.components(path)
            if Self.systemTemporaryRoots.contains(where: { components.starts(with: $0) }) {
                temporary += 1
            } else if let relative = Self.relative(components, to: homeComponents) {
                if let index = Self.places.firstIndex(where: { $0.covers(relative) }) {
                    ranked[index] = Self.places[index].name
                } else {
                    others.append(Self.fallbackName(relative))
                }
            } else {
                others.append(path)
            }
        }
        let known = ranked.sorted { $0.key < $1.key }.map(\.value)
        let unknown = Set(others).subtracting(known).sorted()
        self.init(names: known + unknown, systemTemporaryCount: temporary)
    }

    /// "Couldn't read Chrome, Desktop, Downloads and 2 more.", or nil when no place has a name.
    public var sentence: String? {
        list.map { "Couldn't read \($0)." }
    }

    /// The scan warning. With access on, it does not ask for it again.
    public func warning(accessGranted: Bool) -> String? {
        guard !accessGranted else { return sentence }
        return list.map { "Couldn't read \($0) without Full Disk Access." }
    }

    private var list: String? {
        guard let last = names.last else { return nil }
        let shown = names.prefix(Self.maxNamed)
        if names.count > shown.count { return shown.joined(separator: ", ") + " and \(names.count - shown.count) more" }
        return names.count == 1 ? last : shown.dropLast().joined(separator: ", ") + " and " + last
    }

    private static func components(_ path: String) -> [String] {
        URL(fileURLWithPath: path).standardizedFileURL.pathComponents
    }

    private static func relative(_ components: [String], to home: [String]) -> [String]? {
        components.count > home.count && components.starts(with: home) ? Array(components.dropFirst(home.count)) : nil
    }

    /// `~/Library/<folder>/<name>` for Library, else the top folder of home.
    private static func fallbackName(_ relative: [String]) -> String {
        let depth = relative.first == libraryComponent ? 3 : 1
        return "~/" + relative.prefix(depth).joined(separator: "/")
    }
}
