import Foundation

/// One folder row of the clean list, with the owner that names and icons it.
public struct CleanRow: Identifiable, Equatable, Sendable {
    public let record: FolderRecord
    public let owner: FolderOwner
    public let group: CleanCategory
    /// A Review row the category checkbox may tick; whether it is held back now is the app's question.
    public let mayTickInBulk: Bool

    public var id: String { record.id }
    /// Path below the project root for project rows (`.next`, `apps/web/dist`), else nil.
    public var projectRelativePath: String? {
        guard let root = owner.projectRoot, record.folderPath.hasPrefix(root + "/") else { return nil }
        return String(record.folderPath.dropFirst(root.count + 1))
    }
    public var isSelectable: Bool { group.isSelectable && record.itemCount > 0 }

    public init(record: FolderRecord, owner: FolderOwner, group: CleanCategory, mayTickInBulk: Bool = false) {
        self.record = record
        self.owner = owner
        self.group = group
        self.mayTickInBulk = mayTickInBulk
    }
}

/// A list of the clean list that opens in steps: a category's rows, or its fold of small rows.
public struct CleanRowList: Hashable, Sendable {
    public let group: CleanCategory
    public let isSmall: Bool

    public init(group: CleanCategory, isSmall: Bool) {
        self.group = group
        self.isSmall = isSmall
    }
}

/// One clean category: large rows listed, small rows folded, totals over every row.
public struct CleanSection: Identifiable, Equatable, Sendable {
    public let group: CleanCategory
    /// Rows from `smallRowMaxBytes` up, and a lone smaller one, largest first, capped; `hiddenRowCount` counts the rest.
    public let rows: [CleanRow]
    public let hiddenRowCount: Int
    /// Rows under `smallRowMaxBytes`, largest first, capped; empty when there is only one.
    public let smallRows: [CleanRow]
    public let hiddenSmallRowCount: Int
    /// Selectable row ids, folded and hidden rows included; empty for size-only.
    public let folderIds: Set<String>
    public let safeFolderIds: Set<String>
    public let smallFolderIds: Set<String>
    public let smallSafeFolderIds: Set<String>
    /// Review rows a click on the checkbox may take, folded and hidden rows included.
    public let bulkReviewRows: [CleanRow]
    public let totalBytes: Int64
    public let smallBytes: Int64
    public let hasPartialSize: Bool
    public let smallHasPartialSize: Bool

    public var id: CleanCategory { group }
    public var smallRowCount: Int { smallRows.count + hiddenSmallRowCount }
    public var isSelectable: Bool { !safeFolderIds.isEmpty }
}

/// Builds the clean list from folder records and their owners. Pure; safe off the main actor.
public enum CleanListing {
    /// Rows under this fold into one row per category; decimal MB, as sizes are displayed.
    public static let smallRowMaxBytes: Int64 = 50_000_000
    /// A fold of one row would hide a name and save no space.
    public static let minimumFoldedRows = 2
    public static let defaultMaxRowsShown = 100
    static let sizeOnlyIdPrefix = "size-only|"

    /// Display-only folders for `.advanced` findings (never diagnostics); ids never match a selectable folder.
    public static func sizeOnlyRecords(from findings: [ScanFinding]) -> [FolderRecord] {
        struct Acc { var bytes: Int64 = 0; var count = 0; var partial = false; var note: ReportOnlyNote? }
        var byKey: [String: (category: ScanCategory, path: String, acc: Acc)] = [:]
        for finding in findings where finding.riskLevel == .advanced && finding.category != .diagnostics {
            let path = FolderRollup.rollupFolderPath(for: finding.path)
            let key = "\(sizeOnlyIdPrefix)\(finding.category.rawValue)|\(path)"
            var entry = byKey[key] ?? (finding.category, path, Acc())
            entry.acc.bytes += finding.sizeBytes
            entry.acc.count += 1
            entry.acc.partial = entry.acc.partial || !finding.isSizeComplete
            entry.acc.note = entry.acc.note ?? finding.reportOnlyInside
            byKey[key] = entry
        }
        return byKey.map { key, entry in
            FolderRecord(
                id: key, folderPath: entry.path, category: entry.category, bytes: entry.acc.bytes,
                itemCount: entry.acc.count, riskLevel: .advanced, hasPartialSize: entry.acc.partial,
                reportOnlyInside: entry.acc.note
            )
        }
    }

    /// Browser folders whose every member is a cache the browser rebuilds; one site-data member keeps a folder out.
    public static func rebuildableBrowserIds(in aggregate: FolderAggregate, home: URL) -> Set<String> {
        let ids = aggregate.recordsByFolderId.filter { $0.value.category == .browserCaches }.keys
        return Set(ids.filter { id in
            let members = aggregate.pathsByFolderId[id] ?? []
            return !members.isEmpty && members.allSatisfy {
                ScanPolicy.isRebuildableBrowserCache(URL(fileURLWithPath: $0), home: home)
            }
        })
    }

    /// Review folders whose every member may be ticked in bulk; one other member keeps a folder out. Reads the disk.
    public static func bulkReviewIds(in aggregate: FolderAggregate, home: URL) -> Set<String> {
        let review = aggregate.recordsByFolderId.filter { $0.value.riskLevel == .review }
        return Set(review.filter { id, record in
            let members = aggregate.pathsByFolderId[id] ?? []
            return !members.isEmpty && members.allSatisfy {
                ScanPolicy.mayTickReviewInBulk(URL(fileURLWithPath: $0), category: record.category, home: home)
            }
        }.keys)
    }

    /// One row per record that has a clean category; a record with no owner is `Other`.
    public static func rows(
        records: [FolderRecord], owners: [String: FolderOwner], rebuildableIds: Set<String> = [],
        bulkReviewIds: Set<String> = []
    ) -> [CleanRow] {
        records.compactMap { record in
            let owner = owners[record.id] ?? .other
            return CleanCategory.classify(
                category: record.category, risk: record.riskLevel, owner: owner,
                isRebuildableCache: rebuildableIds.contains(record.id)
            ).map {
                CleanRow(
                    record: record, owner: owner, group: $0,
                    mayTickInBulk: $0.takesReviewInBulk && bulkReviewIds.contains(record.id)
                )
            }
        }
    }

    /// Largest section first, size only last, empty categories left out; `shownCounts` replaces the cap of the lists it names.
    public static func sections(
        rows: [CleanRow],
        maxRowsShown: Int = defaultMaxRowsShown,
        shownCounts: [CleanRowList: Int] = [:]
    ) -> [CleanSection] {
        let cap = { (list: CleanRowList) in max(shownCounts[list] ?? maxRowsShown, 0) }
        return Dictionary(grouping: rows, by: \.group)
            .map { group, members in
                makeSection(
                    group, members, cap: cap(CleanRowList(group: group, isSmall: false)),
                    smallCap: cap(CleanRowList(group: group, isSmall: true))
                )
            }
            .sorted(by: isListedBefore)
    }

    private static func isListedBefore(_ lhs: CleanSection, _ rhs: CleanSection) -> Bool {
        if (lhs.group == .sizeOnly) != (rhs.group == .sizeOnly) { return rhs.group == .sizeOnly }
        return lhs.totalBytes != rhs.totalBytes ? lhs.totalBytes > rhs.totalBytes : lhs.group < rhs.group
    }

    private static func makeSection(
        _ group: CleanCategory, _ members: [CleanRow], cap: Int, smallCap: Int
    ) -> CleanSection {
        let sorted = members.sorted {
            $0.record.bytes != $1.record.bytes ? $0.record.bytes > $1.record.bytes : $0.id < $1.id
        }
        let isFolding = sorted.filter { $0.record.bytes < smallRowMaxBytes }.count >= minimumFoldedRows
        let large = isFolding ? sorted.filter { $0.record.bytes >= smallRowMaxBytes } : sorted
        let small = isFolding ? sorted.filter { $0.record.bytes < smallRowMaxBytes } : []
        let selectable = sorted.filter(\.isSelectable)
        let smallSelectable = small.filter(\.isSelectable)
        return CleanSection(
            group: group,
            rows: Array(large.prefix(cap)),
            hiddenRowCount: max(large.count - cap, 0),
            smallRows: Array(small.prefix(smallCap)),
            hiddenSmallRowCount: max(small.count - smallCap, 0),
            folderIds: Set(selectable.map(\.id)),
            safeFolderIds: safeIds(selectable),
            smallFolderIds: Set(smallSelectable.map(\.id)),
            smallSafeFolderIds: safeIds(smallSelectable),
            bulkReviewRows: selectable.filter { $0.mayTickInBulk && $0.record.riskLevel == .review },
            totalBytes: sorted.reduce(0) { $0 + $1.record.bytes },
            smallBytes: small.reduce(0) { $0 + $1.record.bytes },
            hasPartialSize: sorted.contains { $0.record.hasPartialSize },
            smallHasPartialSize: small.contains { $0.record.hasPartialSize }
        )
    }

    private static func safeIds(_ rows: [CleanRow]) -> Set<String> {
        Set(rows.filter { $0.record.riskLevel == .safe }.map(\.id))
    }
}
