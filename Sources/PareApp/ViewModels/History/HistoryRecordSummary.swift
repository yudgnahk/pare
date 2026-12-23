import Foundation
import PareCore

/// How a History row reads and whether it offers Restore.
enum HistoryItemStatus: Equatable, Sendable {
    case restorable, diskNotConnected, restored, notInTrash, deleted, unfinished
    /// A dry run, or a Trash item whose location was never recorded.
    case recordedOnly

    /// Nil when the row needs no label.
    var label: String? {
        switch self {
        case .restored: return "Restored"
        case .notInTrash: return "Not in Trash"
        case .diskNotConnected: return "Disk not connected"
        case .deleted: return "Deleted"
        case .unfinished: return "Delete unfinished"
        case .restorable, .recordedOnly: return nil
        }
    }

    /// A missing disk keeps the button: it can be connected again while History is open.
    var offersRestore: Bool { self == .restorable || self == .diskNotConnected }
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
    /// Why items stayed; empty when the record does not hold it.
    let skipLines: [SkipReasonLine]

    /// One item has its own Restore button.
    var offersRestoreAll: Bool { rows.filter(\.status.offersRestore).count > 1 }

    /// `places`: where the trashed items are, as far as known.
    init(transaction: CleanupTransaction, places: [CleanupItem: TrashedItemPlace] = [:]) {
        let finished = transaction.items.map {
            ($0, Self.status(of: $0, isDryRun: transaction.isDryRun, place: places[$0]))
        }
        skipLines = transaction.skipped.map(SkipReasonLine.init(group:))
        let unfinished = transaction.unfinishedDeletions.map { ($0, HistoryItemStatus.unfinished) }
        rows = (finished + unfinished).enumerated().map { Row(id: $0.offset, item: $0.element.0, status: $0.element.1) }
        let totals = CleanupRouteTotals(items: transaction.items)
        hasUnfinished = !unfinished.isEmpty
        countText = Self.countText(
            totals: totals, restored: finished.filter { $0.1 == .restored }.count,
            unfinished: unfinished.count, isDryRun: transaction.isDryRun
        )
        icon = Self.icon(totals: totals, hasUnfinished: !unfinished.isEmpty)
        sizeBytes = transaction.items.isEmpty ? nil : transaction.totalBytesCandidates
    }

    static func status(of item: CleanupItem, isDryRun: Bool, place: TrashedItemPlace?) -> HistoryItemStatus {
        if isDryRun { return .recordedOnly }
        if item.route == .permanent { return .deleted }
        if item.trashedPath == nil { return .recordedOnly }
        if item.restoredAt != nil { return .restored }
        switch place {
        case .restored: return .restored
        case .gone: return .notInTrash
        case .diskMissing: return .diskNotConnected
        case .inTrash, .unreadable, nil: return .restorable
        }
    }

    private static func countText(totals: CleanupRouteTotals, restored: Int, unfinished: Int, isDryRun: Bool) -> String {
        let items = "\(totals.count) item\(totals.count == 1 ? "" : "s")"
        let unfinishedText = unfinished == 0 ? nil : "\(unfinished) delete\(unfinished == 1 ? "" : "s") unfinished"
        let itemsText: String?
        switch totals.kind {
        case .empty: itemsText = unfinished == 0 ? "No items recorded" : nil
        case .permanentOnly where !isDryRun: itemsText = "\(items) deleted"
        case .mixed where !isDryRun: itemsText = "\(items), \(totals.permanent.count) deleted"
        default: itemsText = items
        }
        let restoredText = restored == 0 ? nil : "\(restored) restored"
        return [itemsText, restoredText, unfinishedText].compactMap { $0 }.joined(separator: " · ")
    }

    private static func icon(totals: CleanupRouteTotals, hasUnfinished: Bool) -> String {
        if hasUnfinished { return "exclamationmark.triangle.fill" }
        return totals.kind == .permanentOnly ? "xmark.bin.fill" : "trash.fill"
    }
}
