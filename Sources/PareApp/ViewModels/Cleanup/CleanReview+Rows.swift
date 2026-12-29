import Foundation
import PareCore

extension CleanupRouteTotals {
    /// Both routes as one part.
    var whole: Part { permanent.joined(with: trash) }
}

extension CleanupRouteTotals.Part {
    func joined(with other: Self) -> Self {
        .init(
            count: count + other.count, bytes: bytes + other.bytes,
            isSizeComplete: isSizeComplete && other.isSizeComplete
        )
    }
}

extension CleanReview {
    /// One folder of the list, as far as the clean takes it.
    struct Row: Identifiable, Equatable, Sendable {
        /// The list's folder id; the path for a finding the list has no row for.
        let id: String
        let title: String
        let folderPath: String
        let totals: CleanupRouteTotals
        let isReview: Bool
        let onlyCopyCount: Int
        let isProjectHeld: Bool
        /// Held only because nobody could check the project for recent edits.
        let isProjectUnchecked: Bool
        let isHot: Bool

        /// What the user must see row by row is never folded into a count.
        var neverFolds: Bool { isReview || onlyCopyCount > 0 || isProjectUnchecked || !totals.permanent.isEmpty }
    }

    struct Group: Identifiable, Equatable, Sendable {
        /// Nil for findings the list has no row for; they are still cleaned, so still shown.
        let category: CleanCategory?
        /// Biggest first.
        let rows: [Row]
        /// Small rows shown as one line.
        let folded: [Row]
        let totals: CleanupRouteTotals

        var id: Int { category?.rawValue ?? -1 }
        var foldedPart: CleanupRouteTotals.Part { folded.reduce(.zero) { $0.joined(with: $1.totals.whole) } }
    }

    /// Categories biggest first; sums to `totals`.
    var groups: [Group] {
        let listed = Dictionary(grouping: findings) { finding in
            folderIdByPath[finding.path].flatMap { rowsById[$0] == nil ? nil : $0 }
        }
        let made = listed.compactMap { id, members in id.flatMap { rowsById[$0] }.map { row(for: $0, members) } }
        let rowById = Dictionary(made.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Sized by what the clean takes, so the list's own rule decides what is small.
        let sized = made.compactMap { row in rowsById[row.id].map { Self.resized($0, to: row.totals.whole) } }
        let groups = CleanListing.sections(rows: sized, maxRowsShown: .max).map { section -> Group in
            let small = section.smallRows.compactMap { rowById[$0.id] }
            let foldable = small.filter { !$0.neverFolds }
            let isFolding = foldable.count >= CleanListing.minimumFoldedRows
            return Self.group(
                section.group,
                rows: section.rows.compactMap { rowById[$0.id] } + (isFolding ? small.filter(\.neverFolds) : small),
                folded: isFolding ? foldable : []
            )
        }
        let unlisted = (listed[nil] ?? []).map(lonelyRow).sorted(by: Self.isBigger)
        return (groups + (unlisted.isEmpty ? [] : [Self.group(nil, rows: unlisted, folded: [])]))
            .sorted { $0.totals.bytes != $1.totals.bytes ? $0.totals.bytes > $1.totals.bytes : $0.id < $1.id }
    }

    private static func isBigger(_ lhs: Row, _ rhs: Row) -> Bool {
        lhs.totals.bytes != rhs.totals.bytes ? lhs.totals.bytes > rhs.totals.bytes : lhs.id < rhs.id
    }

    private static func group(_ category: CleanCategory?, rows: [Row], folded: [Row]) -> Group {
        let all = rows + folded
        let permanent = all.reduce(CleanupRouteTotals.Part.zero) { $0.joined(with: $1.totals.permanent) }
        let trash = all.reduce(CleanupRouteTotals.Part.zero) { $0.joined(with: $1.totals.trash) }
        return Group(category: category, rows: rows, folded: folded, totals: .init(permanent: permanent, trash: trash))
    }

    private static func resized(_ row: CleanRow, to part: CleanupRouteTotals.Part) -> CleanRow {
        let record = row.record
        return CleanRow(
            record: FolderRecord(
                id: record.id, folderPath: record.folderPath, category: record.category, bytes: part.bytes,
                itemCount: part.count, riskLevel: record.riskLevel, hasPartialSize: !part.isSizeComplete
            ),
            owner: row.owner, group: row.group
        )
    }

    private func row(for listRow: CleanRow, _ members: [ScanFinding]) -> Row {
        row(
            id: listRow.id, title: ScanDashboardViewModel.rowTitle(listRow), folderPath: listRow.record.folderPath,
            members
        )
    }

    private func lonelyRow(_ finding: ScanFinding) -> Row {
        row(
            id: finding.path, title: URL(fileURLWithPath: finding.path).lastPathComponent, folderPath: finding.path,
            [finding]
        )
    }

    private func row(id: String, title: String, folderPath: String, _ members: [ScanFinding]) -> Row {
        let paths = Set(members.map(\.path))
        return Row(
            id: id, title: title, folderPath: folderPath,
            totals: CleanupRouteTotals(findings: members, route: route(for:)),
            isReview: members.contains { $0.riskLevel == .review },
            onlyCopyCount: holds.onlyCopies.intersection(paths).count,
            isProjectHeld: !holds.projectHeld.isDisjoint(with: paths),
            isProjectUnchecked: holds.projectHeld.intersection(paths).isSubset(of: holds.projectUnchecked)
                && !holds.projectUnchecked.isDisjoint(with: paths),
            isHot: !holds.hot.isDisjoint(with: paths)
        )
    }
}
