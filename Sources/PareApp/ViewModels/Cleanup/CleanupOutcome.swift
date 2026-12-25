import Foundation
import PareCore

/// What a finished clean really did, for the result card and banner.
struct CleanupOutcome: Equatable, Sendable {
    let totals: CleanupRouteTotals
    /// Permanent deletes that started and did not finish.
    let unfinishedCount: Int
    /// Items left untouched; unfinished deletes are counted apart.
    let skippedCount: Int
    /// Why they stayed, one line per reason.
    let skipLines: [SkipReasonLine]

    static let empty = CleanupOutcome(totals: .empty)

    init(totals: CleanupRouteTotals, unfinishedCount: Int = 0, skippedCount: Int = 0, skipLines: [SkipReasonLine] = []) {
        self.totals = totals
        self.unfinishedCount = unfinishedCount
        self.skippedCount = skippedCount
        self.skipLines = skipLines
    }

    init(result: CleanupResult) {
        let unfinished = result.transaction?.unfinishedDeletions.count ?? 0
        self.init(
            totals: CleanupRouteTotals(items: result.succeeded),
            unfinishedCount: unfinished,
            // The engine lists an unfinished delete under `skipped` too.
            skippedCount: max(0, result.skipped.count - unfinished),
            skipLines: SkipReasonLine.lines(after: result.skipped)
        )
    }

    var hasItemsInTrash: Bool { !totals.trash.isEmpty }
}
