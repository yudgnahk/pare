import Foundation
import PareCore

// MARK: - Result

extension CleanTaskText {
    /// `4 GB freed now`, `Nothing was cleaned`, `Restored 2 of 3 items.`, `Cleaning failed`.
    static func resultTitle(_ result: CleanTaskResult) -> String {
        switch result.kind {
        case .cleaned(let outcome):
            guard let headline = outcome.headline else { return outcome.emptyHeadline }
            return "\(ScanReportPresenter.formatBytes(headline.bytes)) \(headline.label)"
        case .undone(let restored, let failed, let report):
            return report?.title ?? CleanupProgressText.undone(restored: restored, failed: failed)
        case .failed:
            return failedTitle
        }
    }

    static func resultHeader(_ result: CleanTaskResult) -> TaskHeaderModel {
        let title = resultTitle(result)
        let facts: String?
        if case .cleaned(let outcome) = result.kind { facts = resultFacts(outcome) } else { facts = nil }
        let said = resultNotes(result).map(\.text) + resultKept(result).map(\.text) + resultWarnings(result)
        return TaskHeaderModel(
            backTitle: AppDestination.smartScan.title, title: title, facts: facts,
            announcement: ([title] + said).joined(separator: " ")
        )
    }

    /// Nil for a complete clean: the headline says it.
    static func resultFacts(_ outcome: CleanupOutcome) -> String? {
        switch outcome.completion {
        case .complete: return nil
        case .unfinished: return "Cleanup not finished"
        case .nothing: return "No changes"
        }
    }

    /// The lines under the header: what went where, what did not finish, what the disk gained.
    static func resultNotes(_ result: CleanTaskResult) -> [Note] {
        switch result.kind {
        case .cleaned(let outcome):
            return [
                outcome.trashLine.map { Note(kind: .trash, text: $0) },
                outcome.unfinishedLine.map { Note(kind: .problem, text: $0) },
            ].compactMap { $0 } + reclaimNotes(result.reclaim)
        case .undone(_, _, let report):
            return undoneLines(report).map { Note(kind: .problem, text: $0) }
        case .failed(let message):
            return [Note(kind: .problem, text: message)]
        }
    }

    /// Shown only for a measured clean, as on the old card.
    private static func reclaimNotes(_ reclaim: ReclaimSummary?) -> [Note] {
        guard let reclaim, reclaim.measuredBytes != nil else { return [] }
        return [Note(kind: .plain, text: reclaim.text)] + (reclaim.trashHint.map { [Note(kind: .trash, text: $0)] } ?? [])
    }

    /// Which items stayed in the Trash and why; the history failure is a footer warning instead.
    private static func undoneLines(_ report: RestoreReport?) -> [String] {
        (report?.detail ?? "").split(separator: "\n").map(String.init).filter { $0 != RestoreReport.saveFailed }
    }

    /// Why items stayed, one line per reason; each opens to its items.
    static func resultKept(_ result: CleanTaskResult) -> [SkipReasonLine] {
        guard case .cleaned(let outcome) = result.kind else { return [] }
        return outcome.skipLines
    }

    /// The items behind a kept or left-out line, then "and N more".
    static func itemLines(of line: SkipReasonLine) -> [TaskItemLine] {
        let items = line.items.enumerated().map { index, item in
            TaskItemLine(
                id: "\(line.id)|\(index)", title: (item.path as NSString).lastPathComponent, path: item.path,
                note: item.detail, showsFinder: true
            )
        }
        return items + (line.moreText.map { [TaskItemLine(id: "\(line.id)|more", title: $0)] } ?? [])
    }

    /// History could not be saved: stays in view above the buttons.
    static func resultWarnings(_ result: CleanTaskResult) -> [String] {
        switch result.kind {
        case .cleaned:
            return result.historySaveFailed ? [CleanupOutcome.historyWarning(canUndo: result.canUndo)] : []
        case .undone(_, _, let report):
            return report?.recordSaveFailed == true ? [RestoreReport.saveFailed] : []
        case .failed:
            return []
        }
    }

    /// Undo and Open Trash after a clean, Try Again after an Undo that left items; the frame adds Done.
    static func resultFooter(
        _ result: CleanTaskResult, waitingFor: String?, undo: @escaping () -> Void, openTrash: @escaping () -> Void
    ) -> TaskFooterModel {
        let waiting = waitingFor.map(TaskBusyText.waiting(for:))
        let canUndo = result.canUndo
        switch result.kind {
        case .cleaned(let outcome):
            let undoAction = TaskAction(title: undoTitle, symbol: undoSymbol, isEnabled: waitingFor == nil, run: undo)
            let trash = TaskAction(title: TrashOpener.title, symbol: trashSymbol, run: openTrash)
            return TaskFooterModel(
                note: waiting ?? (canUndo ? outcome.undoHelp + "." : nil),
                secondary: (canUndo ? [undoAction] : []) + (outcome.hasItemsInTrash ? [trash] : []),
                warnings: resultWarnings(result)
            )
        case .undone:
            let retry = TaskAction(title: retryTitle, isEnabled: waitingFor == nil, run: undo)
            return TaskFooterModel(
                note: canUndo ? waiting : nil, secondary: canUndo ? [retry] : [], warnings: resultWarnings(result)
            )
        case .failed:
            return TaskFooterModel()
        }
    }
}
