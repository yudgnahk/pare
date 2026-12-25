import Foundation

/// Whether a folder Pare knows by name can be listed.
// Listing, not `fileExists`: macOS can make a protected folder look missing, and only listing gives EPERM.
public enum KnownFolderAccess: Sendable, Equatable {
    case readable([String])
    case absent
    /// The folder is there and macOS refused to list it.
    case denied
    case failed

    public typealias Lister = @Sendable (URL) throws -> [String]

    public static let fileSystemLister: Lister = { try FileManager.default.contentsOfDirectory(atPath: $0.path) }

    public static func probe(_ folder: URL, list: Lister) -> KnownFolderAccess {
        // Listing a cloud-only folder would download it.
        guard !isCloudOnly(folder) else { return .absent }
        do {
            return .readable(try list(folder))
        } catch {
            if FullDiskAccessChecker.isPermissionError(error) { return .denied }
            return FullDiskAccessChecker.isNotFoundError(error) ? .absent : .failed
        }
    }

    /// The folders of `folders` that macOS refused to list.
    public static func deniedPaths(among folders: [URL], list: Lister) -> Set<String> {
        Set(folders.filter { probe($0, list: list) == .denied }.map(\.path))
    }

    /// Denied Chromium data roots, or their denied profiles: macOS 27 refuses a profile without asking.
    public static func deniedChromiumPaths(home: URL, list: Lister) -> Set<String> {
        var denied: Set<String> = []
        for root in ScanPolicy.chromiumBrowserDataRoots {
            let folder = home.appending(path: "Library/Application Support/" + root.relativePath)
            switch probe(folder, list: list) {
            case .denied:
                denied.insert(folder.path)
            case .readable(let names):
                let profiles = names.filter(ScanPolicy.isChromiumProfileName).map { folder.appending(path: $0) }
                denied.formUnion(deniedPaths(among: profiles, list: list))
            case .absent, .failed:
                continue
            }
        }
        return denied
    }

    private static func isCloudOnly(_ folder: URL) -> Bool {
        var info = stat()
        return lstat(folder.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }
}
