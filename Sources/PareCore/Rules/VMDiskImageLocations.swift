import Foundation

/// Lima and minikube homes to search, from default spellings and `LIMA_HOME`/`COLIMA_HOME`/`XDG_CONFIG_HOME`/`MINIKUBE_HOME`.
enum VMDiskRoots {
    struct LimaRoot: Equatable {
        let url: URL
        let isColima: Bool
    }

    static func resolve(environment: [String: String], home: URL) -> (lima: [LimaRoot], minikube: [URL]) {
        func declared(_ key: String) -> URL? { declaredPath(environment[key], home: home) }
        // Colima roots first, so a LIMA_HOME pointing into Colima's home keeps Colima's copy.
        let lima: [LimaRoot?] = [
            LimaRoot(url: home.appending(path: ".colima/_lima"), isColima: true),
            declared("COLIMA_HOME").map { LimaRoot(url: $0.appending(path: "_lima"), isColima: true) },
            // Colima falls back to the XDG config home when `~/.colima` is missing.
            declared("XDG_CONFIG_HOME").map { LimaRoot(url: $0.appending(path: "colima/_lima"), isColima: true) },
            LimaRoot(url: home.appending(path: ".config/colima/_lima"), isColima: true),
            LimaRoot(url: home.appending(path: ".lima"), isColima: false),
            declared("LIMA_HOME").map { LimaRoot(url: $0, isColima: false) },
        ]
        // minikube appends `.minikube` to MINIKUBE_HOME unless it already ends with it.
        let minikube: [URL?] = [
            home.appending(path: ".minikube"),
            declared("MINIKUBE_HOME").map { $0.lastPathComponent == ".minikube" ? $0 : $0.appending(path: ".minikube") },
        ]
        return (unique(lima.compactMap { $0 }, by: \.url), unique(minikube.compactMap { $0 }, by: { $0 }))
    }

    /// An absolute, non-root, non-home path from an environment value; anything else is ignored.
    static func declaredPath(_ value: String?, home: URL) -> URL? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              trimmed.hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: trimmed).standardizedFileURL
        guard url.pathComponents.count > 2, url.path != home.standardizedFileURL.path else { return nil }
        return url
    }

    /// Keeps the first spelling of each physical folder; the key resolves symlinks so a linked root is not scanned twice.
    static func unique<Element>(_ items: [Element], by url: (Element) -> URL) -> [Element] {
        var seen = Set<String>()
        return items.filter {
            seen.insert(ScanPolicy.canonicalPathURL(url($0).resolvingSymlinksInPath()).path.lowercased()).inserted
        }
    }
}

/// One-level directory reads for VM folders; symlinks are never followed.
enum VMDiskFiles {
    struct DiskFile {
        let url: URL
        let modified: Date?
    }

    private static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey,
    ]

    static func childFolders(of folder: URL) -> [URL] {
        entries(of: folder).filter(isRealFolder)
    }

    /// A directory that is not itself a symlink.
    static func isRealFolder(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    static func regularFiles(in folder: URL, named names: [String]) -> [DiskFile] {
        regularFiles(in: folder) { names.contains($0) }
    }

    static func regularFiles(in folder: URL, where matches: (String) -> Bool) -> [DiskFile] {
        entries(of: folder).compactMap { url in
            guard matches(url.lastPathComponent),
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return DiskFile(url: url, modified: values.contentModificationDate)
        }
    }

    // A missing or unreadable home just means that tool is not installed or not visible.
    private static func entries(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
    }
}
