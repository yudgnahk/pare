import Foundation

/// What the system files checks may read; nothing here follows a link.
public struct SystemItemReader: Sendable {
    public enum Kind: Sendable, Equatable {
        case file
        case folder
        case link
        case missing
        /// Unreadable or not a plain file: never proof of anything.
        case other
    }

    static let maxFileBytes = 1 << 20

    public let kind: @Sendable (String) -> Kind
    /// A plain file's bytes; nil for a link, a large file or one that can't be read.
    public let data: @Sendable (String) -> Data?
    public let children: @Sendable (String) -> [String]?

    public init(
        kind: @escaping @Sendable (String) -> Kind,
        data: @escaping @Sendable (String) -> Data?,
        children: @escaping @Sendable (String) -> [String]?
    ) {
        self.kind = kind
        self.data = data
        self.children = children
    }

    public static let live = SystemItemReader(
        kind: liveKind, data: liveData, children: { try? FileManager.default.contentsOfDirectory(atPath: $0) }
    )

    private static let liveKind: @Sendable (String) -> Kind = { path in
        var info = stat()
        guard lstat(path, &info) == 0 else { return errno == ENOENT || errno == ENOTDIR ? .missing : .other }
        switch info.st_mode & S_IFMT {
        case S_IFREG: return .file
        case S_IFDIR: return .folder
        case S_IFLNK: return .link
        default: return .other
        }
    }

    private static let liveData: @Sendable (String) -> Data? = { path in
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= maxFileBytes else { return nil }
        return try? handle.read(upToCount: maxFileBytes)
    }

    /// True when `path` is below `root` and neither `root` nor a folder on the way is a link.
    func isLinkFree(_ path: String, below root: String) -> Bool {
        let rootParts = (root as NSString).pathComponents
        let parts = (path as NSString).pathComponents
        guard parts.count > rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts,
              !parts.contains(".."), !parts.contains(".") else { return false }
        var current = root
        guard kind(current) == .folder else { return false }
        for part in parts[rootParts.count..<(parts.count - 1)] {
            current = (current as NSString).appendingPathComponent(part)
            guard kind(current) == .folder else { return false }
        }
        return true
    }

    /// A property list read without following a link; nil for anything else.
    func plist(at path: String) -> [String: Any]? {
        guard kind(path) == .file, let data = data(path) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    /// `Contents/Info.plist` of a bundle that is a real folder all the way down.
    func infoPlist(ofBundleAt path: String) -> [String: Any]? {
        let file = (path as NSString).appendingPathComponent("Contents/Info.plist")
        guard isLinkFree(file, below: path) else { return nil }
        return plist(at: file)
    }
}
