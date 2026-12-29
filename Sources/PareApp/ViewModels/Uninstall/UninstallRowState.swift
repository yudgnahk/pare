import Foundation
import PareCore

/// What one app's row says in each phase of the uninstall task; pure, so each state can be tested.
enum UninstallRowState: Equatable {
    /// Review: the row describes what would happen.
    case review
    case waiting
    case working(String)
    /// The app's outcome speaks for itself: done, kept or failed.
    case outcome
    case stopped
    case undone(UninstallUndoSummary)

    static let moving = "Moving to Trash…"
    static let cleaning = "Cleaning leftovers…"
    static let puttingBack = "Putting back…"
    static let waitingText = "Waiting"
    static let historyHint = "Undo could not be fully saved. See History."

    struct Inputs {
        let state: AppManagerViewModel.UninstallState
        let outcomes: [AppUninstallOutcome]
        let records: [UninstallRecord]
        let undoQueue: [UUID]
    }

    static func of(_ item: AppUninstallItem, in batch: UninstallBatch, _ inputs: Inputs) -> UninstallRowState {
        let outcome = inputs.outcomes.first { $0.id == item.id }
        let mine = inputs.records.filter { $0.appID == item.id }
        switch inputs.state {
        case .idle, .confirming: return .review
        case .uninstalling:
            guard outcome == nil else { break }
            let current = batch.items.first { candidate in !inputs.outcomes.contains { $0.id == candidate.id } }
            guard current?.id == item.id else { return .waiting }
            return .working(item.bundleState == .gone ? cleaning : moving)
        case .undoing:
            let queued = Set(mine.map(\.id))
            if let first = inputs.undoQueue.first, queued.contains(first) { return .working(puttingBack) }
            if inputs.undoQueue.contains(where: queued.contains) { return .waiting }
        case .finished: break
        }
        if let undone = UninstallUndoSummary(mine) { return .undone(undone) }
        if outcome?.wasStopped == true { return .stopped }
        return outcome == nil ? .review : .outcome
    }

    /// The row's second line; nil leaves it to the Review or the outcome.
    func text(undoSaveFailed: Bool) -> String? {
        switch self {
        case .review, .outcome, .stopped: return nil
        case .waiting: return Self.waitingText
        case .working(let text): return text
        case .undone(let summary): return summary.rowText + (undoSaveFailed ? " · \(Self.historyHint)" : "")
        }
    }
}
