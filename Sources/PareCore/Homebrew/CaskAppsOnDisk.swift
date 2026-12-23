import Foundation

/// What an upgrade did to a cask's apps, judged by their files and not by what Homebrew says.
public enum CaskAppChange: Sendable, Equatable {
    case replaced
    case untouched
    case missing([String])
}

/// The apps of some casks as they lie on disk at one moment.
public struct CaskAppsOnDisk: Sendable {
    /// Homebrew puts a new file in place even when the version text stays the same.
    private struct Stamp: Sendable, Equatable {
        let inode: UInt64
        let modifiedSeconds: Int
        let modifiedNanos: Int

        init?(app path: String) {
            var info = stat()
            guard stat(BrewCask.proofPath(ofApp: path), &info) == 0 else { return nil }
            inode = UInt64(info.st_ino)
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanos = info.st_mtimespec.tv_nsec
        }
    }

    private let paths: [String: Set<String>]
    private let stamps: [String: Stamp]

    /// `extraPaths` by cask token, for apps Homebrew names no path for.
    public init(casks: [BrewCask], extraPaths: [String: String] = [:]) {
        let named = casks.map { ($0.token, Set($0.installedAppPaths)) } + extraPaths.map { ($0.key, [$0.value]) }
        paths = Dictionary(named, uniquingKeysWith: { $0.union($1) }).filter { !$0.value.isEmpty }
        stamps = Set(paths.values.joined()).reduce(into: [:]) { $0[$1] = Stamp(app: $1) }
    }

    /// Compares with the disk now; `casks` as Homebrew lists them now, because an upgrade can rename an app.
    public func changes(casks: [BrewCask]) -> [String: CaskAppChange] {
        paths.reduce(into: [:]) { result, entry in
            let now = casks.first { $0.token == entry.key }?.installedAppPaths ?? []
            result[entry.key] = change(of: entry.value.union(now).sorted())
        }
    }

    private func change(of paths: [String]) -> CaskAppChange {
        let present = paths.compactMap { path in Stamp(app: path).map { (path, $0) } }
        guard !present.isEmpty else { return .missing(paths.map { ($0 as NSString).lastPathComponent }) }
        return present.contains { stamps[$0.0] != $0.1 } ? .replaced : .untouched
    }
}
