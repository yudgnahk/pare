import Foundation

/// What the results screen and the detail screen show of one scan's diagnostics. Pure: it reads findings only.
public struct DiagnosticDigest: Sendable, Equatable {
    public static let defaultMaxRows = 4

    public struct Row: Identifiable, Sendable, Equatable {
        public let id: String
        /// Nil for the folded "yours to remove" row and for a finding without a brief.
        public let kind: DiagnosticKind?
        public let tier: DiagnosticTier
        public let title: String
        public let fact: String?
        public let secondLine: String?
        public let tag: String?
        public let button: DiagnosticAction?
        /// The folded "yours to remove" row: its button opens the detail screen.
        public let opensDetail: Bool
        /// The full reasons, for a tooltip.
        public let detail: String
        public let sizeBytes: Int64
        public let isSizeComplete: Bool
        /// Findings this row stands for.
        public let count: Int
    }

    /// One kind of "yours to remove" items on the detail screen, largest row first.
    public struct Group: Identifiable, Sendable, Equatable {
        public let kind: DiagnosticKind
        public let title: String
        public let fact: String
        public let sizeBytes: Int64
        public let isSizeComplete: Bool
        public let rows: [Row]

        public var id: String { kind.rawValue }
    }

    /// The results screen: at most `maxRows`, the folded "yours to remove" row among them when there is one.
    public let rows: [Row]
    /// Set when the detail screen holds more than `rows` shows; nil means no "Show all" link.
    public let showAllCount: Int?
    /// The detail screen's "Fix now" rows, one per finding; deleted-files holders stay one row.
    public let fixNow: [Row]
    /// The detail screen's "Yours to remove" groups, largest first.
    public let groups: [Group]

    public var isEmpty: Bool { rows.isEmpty }
    public var itemCount: Int { fixNow.count + groups.reduce(0) { $0 + $1.rows.count } }
    public var yoursToRemoveBytes: Int64 { groups.reduce(0) { $0 + $1.sizeBytes } }
    public var isYoursToRemoveSizeComplete: Bool { groups.allSatisfy(\.isSizeComplete) }
    /// Total of the groups, "≥" when any size stopped early; nil without groups.
    public var yoursToRemoveFact: String? {
        groups.isEmpty ? nil : Self.sizeText(yoursToRemoveBytes, isComplete: isYoursToRemoveSizeComplete)
    }

    public static func make(from findings: [ScanFinding], maxRows: Int = defaultMaxRows) -> DiagnosticDigest {
        let entries = findings.filter { $0.category == .diagnostics }.map(Entry.init)
        let fixNowEntries = entries.filter { $0.tier == .fixNow }
        let groups = makeGroups(entries.filter { $0.tier == .yoursToRemove })
        let fixNow = sorted(detailRows(fixNowEntries))
        let folded = foldedRow(for: groups)
        let all = sorted(summaryRows(fixNowEntries) + (folded.map { [$0] } ?? []))
        var rows = Array(all.prefix(max(maxRows, 0)))
        if let folded, !rows.isEmpty, !rows.contains(where: \.opensDetail) {
            rows[rows.count - 1] = folded
        }
        let itemCount = fixNow.count + groups.reduce(0) { $0 + $1.rows.count }
        return DiagnosticDigest(
            rows: rows,
            // "Yours to remove" alone needs no link: its own button opens the detail screen.
            showAllCount: !fixNow.isEmpty && itemCount > rows.count ? itemCount : nil,
            fixNow: fixNow,
            groups: groups
        )
    }

    /// Rows with a size first, largest first; then rows without one in the kinds' fixed order.
    static func sorted(_ rows: [Row]) -> [Row] {
        rows.sorted { left, right in
            if (left.sizeBytes > 0) != (right.sizeBytes > 0) { return left.sizeBytes > 0 }
            if left.sizeBytes != right.sizeBytes { return left.sizeBytes > right.sizeBytes }
            if unsizedRank(left) != unsizedRank(right) { return unsizedRank(left) < unsizedRank(right) }
            return left.id < right.id
        }
    }

    static func sizeText(_ bytes: Int64, isComplete: Bool) -> String {
        ScanReportPresenter.formatFindingSize(bytes: bytes, isComplete: isComplete)
    }

    private static func unsizedRank(_ row: Row) -> Int {
        row.kind?.order ?? (row.opensDetail ? DiagnosticKind.allCases.count : DiagnosticKind.allCases.count + 1)
    }
}
