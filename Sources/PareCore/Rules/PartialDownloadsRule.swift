import Foundation

/// Downloads that stopped part-way in ~/Downloads and Docker Desktop updates stuck in `in_progress`.
/// Explain-only: a browser may still resume a partial file, so the owner should drop it.
public struct PartialDownloadsRule: ScanRule {
    public let id = "partial-downloads"
    public let title = "Unfinished Downloads"
    public let reason = "Download that stopped part-way"
    public let category: ScanCategory = .diagnostics
    public let riskLevel: RiskLevel = .advanced
    public let confidence: Double = 0.8

    public static let defaultMinimumBytes: Int64 = 50 * 1024 * 1024
    /// Anything written more recently may still be downloading.
    public static let minimumIdleDays = 2
    public static let maxFindings = 5
    /// Chrome, Safari, Firefox, Edge/others, Opera.
    static let partialExtensions: Set<String> = ["crdownload", "download", "part", "partial", "opdownload"]
    static let dockerUpdatePath = "Library/Application Support/com.docker.install/in_progress"

    public static let browserAction = "Resume or remove it in your browser's downloads list"
    public static let dockerAction = "Quit Docker Desktop, then delete in_progress in Finder; Docker downloads the update again"

    private let minimumBytes: Int64
    private let now: @Sendable () -> Date

    public init(minimumBytes: Int64 = defaultMinimumBytes, now: @escaping @Sendable () -> Date = { Date() }) {
        self.minimumBytes = minimumBytes
        self.now = now
    }

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    private struct Candidate {
        let url: URL
        let bytes: Int64
        let isComplete: Bool
        let lastWrite: Date
        let headline: String
        let action: String
    }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        let home = environment.homeDirectory
        let reference = now()
        var candidates: [Candidate] = []
        func consider(_ url: URL, headline: (Int) -> String, action: String) {
            guard let lastWrite = Self.lastWrite(of: url) else { return }
            let days = Int(reference.timeIntervalSince(lastWrite) / 86_400)
            guard days >= Self.minimumIdleDays else { return }
            guard let sized = Self.size(of: url, environment: environment), sized.bytes >= minimumBytes else { return }
            candidates.append(Candidate(url: url, bytes: sized.bytes, isComplete: sized.isComplete,
                                        lastWrite: lastWrite, headline: headline(days), action: action))
        }

        let downloads = home.appending(path: "Downloads")
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: downloads, includingPropertiesForKeys: [.isSymbolicLinkKey]
        )) ?? []
        for url in entries.sorted(by: { $0.path < $1.path }) where Self.isPartialName(url.lastPathComponent) {
            guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true else { continue }
            consider(url, headline: { "\"\(url.lastPathComponent)\" stopped \($0) days ago" }, action: Self.browserAction)
        }
        let docker = home.appending(path: Self.dockerUpdatePath)
        if (try? docker.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])).map({
            $0.isDirectory == true && $0.isSymbolicLink != true
        }) == true {
            consider(docker, headline: { "Docker Desktop update stuck for \($0) days" }, action: Self.dockerAction)
        }

        let sorted = candidates.sorted { ($0.bytes, $1.url.path) > ($1.bytes, $0.url.path) }
        let shown = sorted.prefix(Self.maxFindings)
        let hidden = sorted.count - shown.count
        return shown.enumerated().map { index, entry in
            let more = hidden > 0 && index == shown.count - 1 ? " (+\(hidden) more)" : ""
            return ScanFinding(
                category: category,
                riskLevel: riskLevel,
                reason: "\(entry.headline)\(more) — \(entry.action)",
                path: entry.url.path,
                sizeBytes: entry.bytes,
                lastUsed: entry.lastWrite,
                confidence: confidence,
                annotations: [.explainOnly(action: entry.action)],
                isSizeComplete: entry.isComplete
            )
        }
    }

    /// Allocated size of a file, or the indexed size of a bundle or folder.
    static func size(of url: URL, environment: ScanEnvironment) -> (bytes: Int64, isComplete: Bool)? {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        if values.isDirectory == true {
            let sized = environment.sizeIndex.directorySizeResult(url: url)
            return (sized.bytes, sized.isComplete)
        }
        return (values.totalFileAllocatedSize ?? values.fileAllocatedSize).map { (Int64($0), true) }
    }

    /// A browser partial extension, or a `.tmp-` marker left by an interrupted copy or download.
    static func isPartialName(_ name: String) -> Bool {
        let lower = name.lowercased()
        let ext = (lower as NSString).pathExtension
        return partialExtensions.contains(ext) || lower.contains(".tmp-")
    }

    /// Newest modification date of `url` and its direct children: a Safari `.download` bundle grows inside.
    static func lastWrite(of url: URL) -> Date? {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let own = try? url.resourceValues(forKeys: Set(keys)).contentModificationDate else { return nil }
        let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys)) ?? []
        return children.compactMap { try? $0.resourceValues(forKeys: Set(keys)).contentModificationDate }
            .reduce(own) { max($0, $1) }
    }
}
