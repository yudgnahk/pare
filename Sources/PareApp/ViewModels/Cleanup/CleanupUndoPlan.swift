import Foundation
import PareCore

/// The part of a cleanup that Undo can still bring back.
enum CleanupUndoPlan {
    /// The record reduced to its Trash items; nil when none of them can be restored.
    static func restorable(in transaction: CleanupTransaction) -> CleanupTransaction? {
        guard !transaction.isDryRun else { return nil }
        return copy(of: transaction, keeping: transaction.items.filter { $0.route == .trash && $0.restoredAt == nil })
    }

    static func only(_ item: CleanupItem, in transaction: CleanupTransaction) -> CleanupTransaction? {
        transaction.isDryRun ? nil : copy(of: transaction, keeping: [item])
    }

    /// What a second Undo should try: only the items the first one could not restore.
    static func remaining(in transaction: CleanupTransaction, failedPaths: Set<String>) -> CleanupTransaction? {
        copy(of: transaction, keeping: transaction.items.filter { failedPaths.contains($0.originalPath) })
    }

    private static func copy(of transaction: CleanupTransaction, keeping items: [CleanupItem]) -> CleanupTransaction? {
        guard items.contains(where: { $0.trashedPath != nil }) else { return nil }
        return CleanupTransaction(
            id: transaction.id,
            timestamp: transaction.timestamp,
            profileName: transaction.profileName,
            isDryRun: false,
            items: items
        )
    }
}
