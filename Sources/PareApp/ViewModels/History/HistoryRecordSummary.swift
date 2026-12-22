import Foundation
import PareCore

/// How a History row reads and whether it offers Restore.
enum HistoryItemStatus: Equatable, Sendable {
    case restorable, deleted, unfinished
    /// A dry run, or a Trash item whose location was never recorded.
    case recordedOnly

    /// Nil when the row needs no label.
    var label: String? {
        switch self {
        case .deleted: return "Deleted"
        case .unfinished: return "Delete unfinished"
        case .restorable, .recordedOnly: return nil
        }
    }
}

/// One history record as the card shows it.
struct HistoryRecordSummary {
    struct Row: Identifiable {
        /// Position in the record: an unfinished delete can repeat a path.
        let id: Int
        let item: CleanupItem
        let status: HistoryItemStatus
    }

    let rows: [Row]
    let countText: String
    let icon: String
    let hasUnfinished: Bool
    /// Nil when no item finished, so a half-done delete never reads as "0 bytes".
    let sizeBytes: Int64?

    init(transaction: CleanupTransaction) {
        let finished = transaction.items.map { ($0, Self.status(of: $0, isDryRun: transaction.isDryRun)) }
        let unfinished = transaction.unfinishedDeletions.map { ($0, HistoryItemStatus.unfinished) }
        rows = (finished + unfinished).enumerated().map { Row(id: $0.offset, item: $0.element.0, status: $0.element.1) }
        let totals = CleanupRouteTotals(items: transaction.items)
        hasUnfinished = !unfinished.isEmpty
        countText = Self.countText(totals: totals, unfinished: unfinished.count, isDryRun: transaction.isDryRun)
        icon = Self.icon(totals: totals, hasUnfinished: !unfinished.isEmpty)
        sizeBytes = transaction.items.isEmpty ? nil : transaction.totalBytesCandidates
    }

    static func status(of item: CleanupItem, isDryRun: Bool) -> HistoryItemStatus {
        if isDryRun { return .recordedOnly }
        if item.route == .permanent { return .deleted }
        return item.trashedPath == nil ? .recordedOnly : .restorable
    }

    private static func countText(totals: CleanupRouteTotals, unfinished: Int, isDryRun: Bool) -> String {
        let items = "\(totals.count) item\(totals.count == 1 ? "" : "s")"
        let unfinishedText = unfinished == 0 ? nil : "\(unfinished) delete\(unfinished == 1 ? "" : "s") unfinished"
        let itemsText: String?
        switch totals.kind {
        case .empty: itemsText = unfinished == 0 ? "No items recorded" : nil
        case .permanentOnly where !isDryRun: itemsText = "\(items) deleted"
        case .mixed where !isDryRun: itemsText = "\(items), \(totals.permanent.count) deleted"
        default: itemsText = items
        }
        return [itemsText, unfinishedText].compactMap { $0 }.joined(separator: " · ")
    }

    private static func icon(totals: CleanupRouteTotals, hasUnfinished: Bool) -> String {
        if hasUnfinished { return "exclamationmark.triangle.fill" }
        return totals.kind == .permanentOnly ? "xmark.bin.fill" : "trash.fill"
    }
}
