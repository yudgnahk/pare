import Foundation

/// A named set of Review rows that one click adds to the selection.
public struct ReviewPick: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let folderIds: Set<String>

    public init(id: String, title: String, folderIds: Set<String>) {
        self.id = id
        self.title = title
        self.folderIds = folderIds
    }
}

/// Builds the picks of one clean section from rows the caller already has. Pure; never reads the disk.
public enum ReviewPicks {
    /// Days without an edit that make a project's rows join an idle pick.
    public static let idleDayLimits = [30, 90]
    /// Below this many rows the row's own checkbox is the fast way.
    public static let minimumRows = 2
    public static let minimumKinds = 2
    public static let maxPicks = 7
    public static let allId = "all"

    public static func kindId(_ name: String) -> String { "kind:\(name)" }
    public static func idleId(days: Int) -> String { "idle:\(days)" }

    /// The dependency folder name of a row a pick may take. Other Review rows are not restored by a reinstall.
    public static func kind(of row: CleanRow) -> String? {
        let record = row.record
        guard row.isSelectable, record.riskLevel == .review, record.category == .projectArtifacts else { return nil }
        return kind(ofFolder: record.folderPath)
    }

    /// The path's last component when it is a dependency folder name; never reads the disk, as a file URL may.
    public static func kind(ofFolder path: String) -> String? {
        let start = path.lastIndex(of: "/").map(path.index(after:)) ?? path.startIndex
        let name = path[start...].lowercased()
        return ScanPolicy.projectDependencyDirectoryNames.contains(name) ? name : nil
    }

    /// Whole days since the newest edit; an edit dated in the future counts as today.
    public static func idleDays(since newestEdit: Date, now: Date) -> Int {
        max(0, Int(now.timeIntervalSince(newestEdit) / .day))
    }

    /// `idleDays` is keyed by project root; a root without an entry has an unknown age and is never idle.
    public static func make(rows: [CleanRow], idleDays: [String: Int], heldFolderIds: Set<String>) -> [ReviewPick] {
        var all: Set<String> = []
        var kinds: [String: Kind] = [:]
        var idle = idleDayLimits.map { _ in Set<String>() }
        for row in rows where !heldFolderIds.contains(row.id) {
            guard let name = kind(of: row) else { continue }
            all.insert(row.id)
            kinds[name, default: Kind()].add(row)
            guard let days = row.owner.projectRoot.flatMap({ idleDays[$0] }) else { continue }
            for (index, limit) in idleDayLimits.enumerated() where days >= limit { idle[index].insert(row.id) }
        }
        guard all.count >= minimumRows else { return [] }
        var picks = [ReviewPick(id: allId, title: "All", folderIds: all)]
        if kinds.count >= minimumKinds {
            picks += kinds.sorted { ($1.value.bytes, $0.key) < ($0.value.bytes, $1.key) }
                .map { ReviewPick(id: kindId($0.key), title: $0.key, folderIds: $0.value.ids) }
        }
        // An idle pick equal to All would be the same click under another name.
        for (limit, ids) in zip(idleDayLimits, idle) where !ids.isEmpty && ids.count < all.count {
            picks.append(ReviewPick(id: idleId(days: limit), title: "Idle \(limit)+ days", folderIds: ids))
        }
        return Array(picks.prefix(maxPicks))
    }

    private struct Kind {
        var ids: Set<String> = []
        var bytes: Int64 = 0

        mutating func add(_ row: CleanRow) {
            ids.insert(row.id)
            bytes += row.record.bytes
        }
    }
}
