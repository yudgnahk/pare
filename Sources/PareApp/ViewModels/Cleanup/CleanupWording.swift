import Foundation
import PareCore

// MARK: - Before a clean

extension CleanupRouteTotals {
    /// Nil when nothing is deleted for good.
    var freesNowLine: String? {
        permanent.isEmpty ? nil : "Deleted for good: \(Self.size(permanent)) · can't be undone"
    }

    /// Nil when nothing goes to the Trash.
    var movesToTrashLine: String? {
        trash.isEmpty ? nil : "Moves to Trash: \(Self.size(trash)) · can be undone"
    }

    /// Said when a clean is large enough that Spotlight may be busy for a while.
    static let spotlightNotice = "Spotlight may reindex."

    /// `3 items selected`.
    var selectedLine: String { "\(count) item\(count == 1 ? "" : "s") selected" }

    var confirmTitle: String {
        switch kind {
        case .permanentOnly: return "Delete Now"
        case .trashOnly: return "Move to Trash"
        case .mixed, .empty: return "Clean Now"
        }
    }

    var icon: String {
        switch kind {
        case .permanentOnly: return "xmark.bin"
        case .trashOnly: return "trash"
        case .mixed, .empty: return "sparkles"
        }
    }

    /// Label of the action bar's button, which opens the sheet.
    var actionTitle: String {
        let size = ScanReportPresenter.formatBytes(bytes)
        switch kind {
        case .permanentOnly: return "Delete \(size)"
        case .trashOnly: return "Move \(size) to Trash"
        case .mixed: return "Clean \(size)"
        case .empty: return "Clean"
        }
    }

    /// Second line of the action bar.
    var actionSubtitle: String {
        switch kind {
        case .permanentOnly: return "Deleted for good, can't be undone"
        case .trashOnly: return "Goes to the Trash, can be undone"
        case .mixed: return "Frees \(Self.size(permanent)) now, rest to Trash"
        case .empty: return "Tick items to clean"
        }
    }

    private static func size(_ part: Part) -> String {
        ScanReportPresenter.formatFindingSize(bytes: part.bytes, isComplete: part.isSizeComplete)
    }
}

// MARK: - After a clean

extension CleanupOutcome {
    struct Headline: Equatable {
        let bytes: Int64
        let label: String
    }

    static let nothingCleaned = "Nothing was cleaned"
    /// Shown when no item was fully removed.
    var emptyHeadline: String { unfinishedCount > 0 ? "Nothing was fully removed" : Self.nothingCleaned }

    enum Completion: Equatable { case complete, unfinished, nothing }

    var completion: Completion {
        if unfinishedCount > 0 { return .unfinished }
        return totals.kind == .empty ? .nothing : .complete
    }

    /// Small capitals above the result card's headline.
    var eyebrow: String {
        switch completion {
        case .complete: return "CLEANUP COMPLETE"
        case .unfinished: return "CLEANUP NOT FINISHED"
        case .nothing: return "NO CHANGES"
        }
    }

    /// Undo keeps working from the card itself, which holds the record in memory.
    static func historyWarning(canUndo: Bool) -> String {
        "History could not be fully saved" + (canUndo ? ". Undo from here." : "")
    }

    /// The result card's big number; nil when nothing was cleaned.
    var headline: Headline? {
        switch totals.kind {
        case .permanentOnly, .mixed: return Headline(bytes: totals.permanent.bytes, label: "freed now")
        case .trashOnly: return Headline(bytes: totals.trash.bytes, label: "moved to Trash")
        case .empty: return nil
        }
    }

    /// The Trash share of a mixed clean; the headline already says it for a Trash-only one.
    var trashLine: String? {
        guard totals.kind == .mixed else { return nil }
        return "\(ScanReportPresenter.formatBytes(totals.trash.bytes)) moved to Trash"
    }

    var unfinishedLine: String? {
        guard unfinishedCount > 0 else { return nil }
        return unfinishedCount == 1
            ? "1 delete did not finish; part of it may be gone"
            : "\(unfinishedCount) deletes did not finish; parts of them may be gone"
    }

    /// What Undo brings back: a permanent delete stays gone.
    var undoHelp: String {
        totals.permanent.isEmpty ? "Put everything back" : "Put back what went to the Trash"
    }

    /// The result card's lines between the headline and the skip reasons.
    var detailLines: [String] { [trashLine, unfinishedLine].compactMap { $0 } }

    /// One-line title for the Disk Analyzer banner.
    func bannerTitle(recordFailed: Bool) -> String {
        let notes = [
            unfinishedCount > 0 ? "\(unfinishedCount) unfinished" : nil,
            skippedCount > 0 ? "\(skippedCount) skipped" : nil,
            recordFailed ? "history record failed" : nil,
        ].compactMap { $0 }
        return ([cleanedText] + notes).joined(separator: " · ")
    }

    private var cleanedText: String {
        let freed = "Freed \(ScanReportPresenter.formatBytes(totals.permanent.bytes))"
        let trashed = "\(ScanReportPresenter.formatBytes(totals.trash.bytes)) moved to Trash"
        switch totals.kind {
        case .permanentOnly: return freed
        case .trashOnly: return trashed
        case .mixed: return "\(freed) · \(trashed)"
        case .empty: return emptyHeadline
        }
    }
}

// MARK: - Progress and undo

enum CleanupProgressText {
    static let cleaning = "Cleaning…"
    static let undoing = "Restoring items from Trash…"

    static func undone(restored: Int, failed: Int) -> String {
        guard failed > 0 else { return "\(restored) item\(restored == 1 ? "" : "s") restored." }
        return "Restored \(restored) of \(restored + failed) items."
    }
}
