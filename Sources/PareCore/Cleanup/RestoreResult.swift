import Foundation

/// One item a restore left where it was, and why.
public struct RestoreFailure: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        /// Something sits at the old path; it is never overwritten or merged.
        case replaced
        case notInTrash
        case trashUnreadable
        case diskNotConnected
        /// The clean or uninstall that writes this record has not ended.
        case stillRunning
        /// `brew uninstall` deletes for good an app that comes back while it runs.
        case homebrewBusy
        case noTrashLocation
        case deletedForGood
        case dryRun
        case moveFailed(String)
    }

    public let path: String
    public let reason: Reason

    public init(path: String, reason: Reason) {
        self.path = path
        self.reason = reason
    }

    /// Whether the same restore can work later, once the user has done something about the reason.
    public var canRetry: Bool {
        switch reason {
        case .replaced, .trashUnreadable, .diskNotConnected, .stillRunning, .homebrewBusy, .moveFailed: return true
        case .notInTrash, .noTrashLocation, .deletedForGood, .dryRun: return false
        }
    }

    public var message: String {
        switch reason {
        case .replaced: return "A new copy is already there. The old one stays in the Trash."
        case .notInTrash: return "No longer in the Trash."
        case .trashUnreadable: return "Pare can't read the Trash. Allow Full Disk Access."
        case .diskNotConnected: return "Its disk isn't connected."
        case .stillRunning: return "Still running. Try again when it's done."
        case .homebrewBusy: return "Homebrew is busy. Try again in a moment."
        case .noTrashLocation: return "Its place in the Trash wasn't saved."
        case .deletedForGood: return "Deleted for good."
        case .dryRun: return "Nothing was moved."
        case .moveFailed(let detail): return "Couldn't be moved: \(detail)"
        }
    }
}

public struct RestoreResult: Sendable {
    /// Original paths that are back, by this restore or an earlier one.
    public let restored: [String]
    public let failed: [RestoreFailure]
    /// The record as it now stands, with the restored items marked.
    public let record: CleanupTransaction
    /// Non-nil when the marks could not be saved or the stored record not read; the moves themselves are done.
    public let recordSaveError: String?

    public init(restored: [String], failed: [RestoreFailure], record: CleanupTransaction, recordSaveError: String?) {
        self.restored = restored
        self.failed = failed
        self.record = record
        self.recordSaveError = recordSaveError
    }
}
