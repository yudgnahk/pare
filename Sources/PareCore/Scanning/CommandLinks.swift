import Foundation

/// Command folders and launch agents that can depend on an old version while nothing from it runs.
public struct CommandLinkSources: Sendable {
    /// Longer symlink chains are loops or broken.
    private static let maximumHops = 16
    private static let tokenSeparators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":;,=\"'"))

    let home: URL
    let commandDirectories: [URL]

    public init(home: URL, systemCommandDirectories: [URL]) {
        self.home = home
        commandDirectories = [home.appending(path: ".local/bin"), home.appending(path: "bin")] + systemCommandDirectories
    }

    public static func current() -> CommandLinkSources { ScanEnvironment.current().commandLinkSources }

    /// Read from disk on every call; nil when a folder, link or agent exists but cannot be read.
    public func targets() -> CommandLinkTargets? {
        var paths: [String] = []
        for directory in commandDirectories {
            guard let found = Self.linkTargets(in: directory) else { return nil }
            paths += found
        }
        guard let texts = agentTexts() else { return nil }
        for text in texts {
            let tokens = [text] + text.components(separatedBy: Self.tokenSeparators)
            paths += tokens.filter { $0.hasPrefix("/") }.flatMap(Self.hops)
        }
        return CommandLinkTargets(paths: paths, texts: texts)
    }

    /// `~/.foo/bin/foo` often links into `~/.foo/versions/<version>`; nil when such a folder cannot be read.
    static func ownBinTargets(for version: URL) -> CommandLinkTargets? {
        let parent = version.deletingLastPathComponent()
        var paths: [String] = []
        for folder in [parent, parent.deletingLastPathComponent()] {
            guard let found = linkTargets(in: folder.appending(path: "bin")) else { return nil }
            paths += found
        }
        return CommandLinkTargets(paths: paths, texts: [])
    }

    private static func linkTargets(in directory: URL) -> [String]? {
        // `~/bin` can itself be a link into a version folder.
        let own = hops(from: directory.path)
        let resolved = directory.resolvingSymlinksInPath()
        guard exists(resolved) else { return own }
        guard let listing = DirectoryListing.contents(of: resolved) else { return nil }
        var targets = own
        for entry in listing.entries where entry.kind == .symbolicLink {
            let path = listing.url(of: entry).path
            guard (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil else { return nil }
            targets += hops(from: path)
        }
        return targets
    }

    /// Every step of a symlink chain, because a link may pass through a version folder on its way elsewhere.
    private static func hops(from path: String) -> [String] {
        var found: [String] = []
        var current = URL(fileURLWithPath: path)
        for _ in 0..<maximumHops {
            let folder = current.deletingLastPathComponent().resolvingSymlinksInPath()
            found += [current.path, folder.appending(path: current.lastPathComponent).path]
            guard let next = try? FileManager.default.destinationOfSymbolicLink(atPath: current.path) else { break }
            current = next.hasPrefix("/") ? URL(fileURLWithPath: next) : URL(fileURLWithPath: folder.path + "/" + next)
        }
        return found + [current.resolvingSymlinksInPath().path]
    }

    /// Every string in the user's launch agents, with the home folder spelled out.
    private func agentTexts() -> [String]? {
        let folder = home.appending(path: "Library/LaunchAgents").resolvingSymlinksInPath()
        guard Self.exists(folder) else { return [] }
        guard let listing = DirectoryListing.contents(of: folder) else { return nil }
        var texts: [String] = []
        for entry in listing.entries where entry.name.lowercased().hasSuffix(".plist") {
            let file = listing.url(of: entry)
            guard Self.exists(file.resolvingSymlinksInPath()) else { continue }
            guard let data = try? Data(contentsOf: file) else { return nil }
            // launchd cannot load a file that is no property list either.
            guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) else { continue }
            texts += Self.strings(in: plist).map(expandingHome)
        }
        return texts
    }

    private static func strings(in value: Any) -> [String] {
        switch value {
        case let text as String: return [text]
        case let list as [Any]: return list.flatMap(strings)
        // `KeepAlive.PathState` uses paths as keys.
        case let table as [String: Any]: return table.flatMap { [$0.key] + strings(in: $0.value) }
        default: return []
        }
    }

    private func expandingHome(_ text: String) -> String {
        let expanded = text.replacingOccurrences(of: "${HOME}", with: home.path)
            .replacingOccurrences(of: "$HOME", with: home.path)
        guard expanded.hasPrefix("~/") else { return expanded.replacingOccurrences(of: " ~/", with: " \(home.path)/") }
        return home.path + expanded.dropFirst()
    }

    /// Only "no such file" counts as missing; a folder that may not be looked at exists.
    private static func exists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 || (errno != ENOENT && errno != ENOTDIR)
    }
}

/// Where commands and launch agents lead, as read by `CommandLinkSources`.
public struct CommandLinkTargets: Sendable {
    private let pathKeys: Set<String>
    private let texts: [String]

    init(paths: [String], texts: [String]) {
        pathKeys = Set(paths.map(ScanPolicy.canonicalPathKey))
        self.texts = texts.map { $0.lowercased() }
    }

    /// True when one of them leads to `folder` or anything inside it.
    public func pointInto(_ folder: URL) -> Bool {
        let resolved = folder.resolvingSymlinksInPath()
        let keys = Set([folder.path, resolved.path].map(ScanPolicy.canonicalPathKey))
        let spellings = keys.union([folder.path.lowercased(), resolved.path.lowercased()])
        return pathKeys.contains { path in keys.contains { path == $0 || path.hasPrefix($0 + "/") } }
            || texts.contains { text in spellings.contains { Self.mentions($0, in: text) } }
    }

    /// Whole names only: `/tool/1.0.0` is not mentioned by `/tool/1.0.0-beta/run`.
    private static func mentions(_ path: String, in text: String) -> Bool {
        var start = text.startIndex
        while let match = text.range(of: path, range: start..<text.endIndex) {
            guard match.upperBound < text.endIndex else { return true }
            let next = text[match.upperBound]
            if !next.isLetter, !next.isNumber, !"._-+".contains(next) { return true }
            start = match.upperBound
        }
        return false
    }
}
