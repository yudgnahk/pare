import Foundation

/// One owner chip's reclaimable total, before folding.
public struct OwnerChipTotal: Equatable, Sendable {
    public let id: String
    public let title: String
    public let bytes: Int64
    /// Folders nobody known owns; they fold whatever their size.
    public let isUnknownOwner: Bool

    public init(id: String, title: String, bytes: Int64, isUnknownOwner: Bool = false) {
        self.id = id
        self.title = title
        self.bytes = bytes
        self.isUnknownOwner = isUnknownOwner
    }
}

/// Which owners get their own filter chip and which join `Other`.
public struct OwnerChipFolding: Equatable, Sendable {
    public static let minSharePercent: Int64 = 2
    public static let minBytes: Int64 = 100_000_000
    public static let maxBig = 5

    /// Chip ids shown on their own, largest first.
    public let bigIds: [String]
    /// Every other chip id, the unknown owner included.
    public let foldedIds: Set<String>
    public let otherBytes: Int64
    /// Folded owners that are known, so not the unknown owner.
    public let foldedKnownCount: Int
    /// Set when exactly one known owner folded.
    public let singleFoldedTitle: String?
    public let largestFoldedKnownBytes: Int64
    public let hasUnknownOwner: Bool
    /// The smallest size that can earn a chip in this scan.
    public let lineBytes: Int64

    public static let empty = fold([])

    public static func fold(
        _ totals: [OwnerChipTotal],
        minSharePercent: Int64 = minSharePercent, minBytes: Int64 = minBytes, maxBig: Int = maxBig
    ) -> OwnerChipFolding {
        let all = totals.reduce(Int64(0)) { $0 + $1.bytes }
        let line = max(minBytes, shareLine(of: all, percent: minSharePercent))
        let ranked = totals.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.title < $1.title }
        let big = ranked.filter { !$0.isUnknownOwner && $0.bytes >= line }.prefix(max(0, maxBig))
        let bigIds = Set(big.map(\.id))
        let folded = ranked.filter { !bigIds.contains($0.id) }
        let known = folded.filter { !$0.isUnknownOwner }
        return OwnerChipFolding(
            bigIds: big.map(\.id),
            foldedIds: Set(folded.map(\.id)),
            otherBytes: folded.reduce(0) { $0 + $1.bytes },
            foldedKnownCount: known.count,
            singleFoldedTitle: known.count == 1 ? known.first?.title : nil,
            largestFoldedKnownBytes: known.first?.bytes ?? 0,
            hasUnknownOwner: folded.count > known.count,
            lineBytes: line
        )
    }

    /// `percent` of `total`, rounded up so a chip one byte short stays folded.
    private static func shareLine(of total: Int64, percent: Int64) -> Int64 {
        let (product, overflow) = total.multipliedReportingOverflow(by: percent)
        guard !overflow else { return total / 100 * percent }
        return (product + 99) / 100
    }
}
