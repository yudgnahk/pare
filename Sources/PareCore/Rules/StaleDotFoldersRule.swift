import Foundation

/// Large dot folders in the home folder that nothing has written for months, usually left by a tool
/// no longer used. Explain-only: Pare can't tell whether the tool will want its data back.
public struct StaleDotFoldersRule: ScanRule {
    public let id = "stale-dot-folders"
    public let title = "Unused Tool Folders"
    public let reason = "Home dot folder untouched for months"
    public let category: ScanCategory = .diagnostics
    public let riskLevel: RiskLevel = .advanced
    public let confidence: Double = 0.6

    public static let defaultMinimumBytes: Int64 = 500 * 1024 * 1024
    public static let minimumIdleDays = 90
    public static let maxFindings = 5
    /// Entries read per folder for its newest write; a folder too big to check is assumed active.
    static let activityEntryBudget = 5_000
    static let activityDepth = 2
    /// Credentials, shell state and app-wide stores: never suggested for deletion, however idle.
    static let excludedNames: Set<String> = [
        ".trash", ".ssh", ".gnupg", ".aws", ".azure", ".kube", ".password-store", ".config", ".local",
        ".cache", ".docker", ".vscode", ".cursor", ".npm", ".cargo", ".rustup", ".m2", ".gradle", ".android",
    ]

    private let minimumBytes: Int64
    private let now: @Sendable () -> Date

    public init(minimumBytes: Int64 = defaultMinimumBytes, now: @escaping @Sendable () -> Date = { Date() }) {
        self.minimumBytes = minimumBytes
        self.now = now
    }

    public static func action(for name: String) -> String {
        "Delete \(name) in Finder if you no longer use the tool that made it"
    }

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        let home = environment.homeDirectory
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let children = try? FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: keys)
        else { return [] }
        let reference = now()
        var candidates: [(url: URL, bytes: Int64, complete: Bool, newest: Date, days: Int)] = []
        for folder in children.sorted(by: { $0.path < $1.path }) where !Task.isCancelled {
            let name = folder.lastPathComponent
            guard name.hasPrefix("."), !Self.excludedNames.contains(name.lowercased()),
                  let values = try? folder.resourceValues(forKeys: Set(keys)),
                  values.isDirectory == true, values.isSymbolicLink != true,
                  !ScanPolicy.isNeverCleanPath(folder),
                  !ScanPolicy.holdsNeverCleanLocation(folder, home: home),
                  let newest = Self.newestWrite(in: folder) else { continue }
            let days = Int(reference.timeIntervalSince(newest) / 86_400)
            guard days > Self.minimumIdleDays else { continue }
            let sized = environment.sizeIndex.directorySizeResult(url: folder)
            guard sized.bytes >= minimumBytes else { continue }
            candidates.append((folder, sized.bytes, sized.isComplete, newest, days))
        }
        let sorted = candidates.sorted { ($0.bytes, $1.url.path) > ($1.bytes, $0.url.path) }
        let shown = sorted.prefix(Self.maxFindings)
        let hidden = sorted.count - shown.count
        return shown.enumerated().map { index, entry in
            let more = hidden > 0 && index == shown.count - 1 ? " (+\(hidden) more)" : ""
            let name = entry.url.lastPathComponent
            let action = Self.action(for: "~/\(name)")
            return ScanFinding(
                category: category,
                riskLevel: riskLevel,
                reason: "~/\(name) untouched for \(entry.days) days\(more) — \(action)",
                path: entry.url.path,
                sizeBytes: entry.bytes,
                lastUsed: entry.newest,
                confidence: confidence,
                annotations: [.explainOnly(action: action)],
                isSizeComplete: entry.complete
            )
        }
    }

    /// Newest modification date of `folder` and its entries to `activityDepth`; nil when unreadable or over budget.
    static func newestWrite(in folder: URL) -> Date? {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard var newest = try? folder.resourceValues(forKeys: Set(keys)).contentModificationDate,
              let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [])
        else { return nil }
        var visited = 0
        while let url = walker.nextObject() as? URL {
            visited += 1
            guard visited <= activityEntryBudget else { return nil }
            if walker.level >= activityDepth { walker.skipDescendants() }
            if let date = try? url.resourceValues(forKeys: Set(keys)).contentModificationDate, date > newest {
                newest = date
            }
        }
        return newest
    }
}
