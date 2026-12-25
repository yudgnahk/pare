import Foundation
import PareCore

/// Cleanup history as CSV; new columns go last so existing imports keep working.
enum HistoryCSV {
    static let header = "date,profile,file_path,size_bytes,risk_level,is_dry_run,route,finished,restored_at"

    static func text(for transactions: [CleanupTransaction]) -> String {
        ([header] + transactions.flatMap(rows(for:))).joined(separator: "\n")
    }

    private static func rows(for transaction: CleanupTransaction) -> [String] {
        transaction.items.map { row($0, in: transaction, finished: true) }
            + transaction.unfinishedDeletions.map { row($0, in: transaction, finished: false) }
    }

    private static func row(_ item: CleanupItem, in transaction: CleanupTransaction, finished: Bool) -> String {
        let path = item.originalPath.replacingOccurrences(of: "\"", with: "\"\"")
        return [
            transaction.timestamp.ISO8601Format(), transaction.profileName, "\"\(path)\"", "\(item.sizeBytes)",
            item.riskLevelRaw, "\(transaction.isDryRun)", item.route.rawValue, "\(finished)",
            item.restoredAt?.ISO8601Format() ?? "",
        ].joined(separator: ",")
    }
}
