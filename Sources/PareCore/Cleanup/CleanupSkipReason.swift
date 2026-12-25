import Foundation

/// Why an item stayed, in the few kinds a user can tell apart. Raw values are stored in undo records.
public enum CleanupSkipReason: String, Sendable, CaseIterable {
    case inUse, useUnknown, tooRecent, userFiles, tooLarge, unreadable, excluded, stillNeeded, needsReview
    case notIgnoredByGit, gitCheckFailed, activityUnknown, protectedContent, reportOnlyInside, noLongerSafe, neverCleaned
    case link, mounted, gone, noUndoRecord, removeFailed

    /// Nil for a delete that stopped part-way: the item did not simply stay, and it is reported on its own.
    public init?(_ error: CleanupError) {
        switch error {
        case .permanentDeleteFailed(_, _, mayBePartial: true): return nil
        case .inUse(_, let holder): self = InUseGate.isUnverified(holder: holder) ? .useUnknown : .inUse
        case .tooNew, .projectActive: self = .tooRecent
        case .projectActivityUnknown: self = .activityUnknown
        case .holdsUserWork: self = .userFiles
        case .holdsProtectedContent: self = .protectedContent
        case .holdsReportOnly: self = .reportOnlyInside
        case .tooLargeToCheck: self = .tooLarge
        case .contentsUnreadable, .attributesUnreadable: self = .unreadable
        case .excludedByUser, .exclusionsUnreadable: self = .excluded
        case .versionKept: self = .stillNeeded
        case .reviewRequired: self = .needsReview
        case .notGitIgnored: self = .notIgnoredByGit
        case .gitCheckFailed: self = .gitCheckFailed
        case .unsafePath: self = .noLongerSafe
        case .dockerNeverDelete, .workingSetProtected, .searchIndexProtected, .advancedRiskBlocked: self = .neverCleaned
        case .symbolicLinkBlocked: self = .link
        case .mountPointBlocked: self = .mounted
        case .fileNotFound: self = .gone
        case .undoRecordUnavailable: self = .noUndoRecord
        case .trashFailed, .permanentDeleteFailed: self = .removeFailed
        }
    }

    /// Completes "2 items skipped: …", for one item or many.
    var text: String {
        switch self {
        case .inUse: return "in use"
        case .useUnknown: return "couldn't check if in use"
        case .tooRecent: return "too recent"
        case .userFiles: return "may hold your own files"
        case .tooLarge: return "too large to check"
        case .unreadable: return "couldn't be read"
        case .excluded: return "excluded by you"
        case .stillNeeded: return "still needed"
        case .needsReview: return "kept for review"
        case .notIgnoredByGit: return "not ignored by git"
        case .gitCheckFailed: return "couldn't check with git"
        case .activityUnknown: return "couldn't check for recent edits"
        case .protectedContent: return "holds items Pare never cleans"
        case .reportOnlyInside: return ReportOnlyNote.groupText
        case .noLongerSafe: return "no longer safe to clean"
        case .neverCleaned: return "never cleaned by Pare"
        case .link: return "behind a symbolic link"
        case .mounted: return "a disk may be mounted there"
        case .gone: return "already gone"
        case .noUndoRecord: return "couldn't save an undo record"
        case .removeFailed: return "couldn't be removed"
        }
    }
}

/// The items one clean skipped for one reason, as the result card shows them and the undo record keeps them.
public struct CleanupSkipGroup: Codable, Sendable, Equatable {
    public struct Item: Codable, Sendable, Equatable {
        public let path: String
        /// What only this item can say, e.g. the program holding it.
        public let detail: String?

        public init(path: String, detail: String? = nil) {
            self.path = path
            self.detail = detail
        }
    }

    /// Paths kept per reason; `count` has the full number.
    public static let itemLimit = 20

    /// A string, so a reason added by a later version cannot make the whole record unreadable.
    public let reasonRaw: String
    public let count: Int
    public let items: [Item]

    public init(reason: CleanupSkipReason, count: Int, items: [Item]) {
        self.reasonRaw = reason.rawValue
        self.count = count
        self.items = Array(items.prefix(Self.itemLimit))
    }

    public var line: String {
        let text = CleanupSkipReason(rawValue: reasonRaw)?.text
        return "\(count) item\(count == 1 ? "" : "s") skipped" + (text.map { ": \($0)." } ?? ".")
    }

    /// One group per reason, in the order the reasons are declared.
    public static func groups(for skipped: [CleanupSkippedItem]) -> [CleanupSkipGroup] {
        let reasoned = skipped.compactMap { item in CleanupSkipReason(item.error).map { (reason: $0, item: item) } }
        let byReason = Dictionary(grouping: reasoned, by: \.reason)
        return CleanupSkipReason.allCases.compactMap { reason in
            byReason[reason].map { members in
                CleanupSkipGroup(reason: reason, count: members.count, items: members.prefix(itemLimit).map {
                    Item(path: $0.item.path, detail: detail(of: $0.item.error))
                })
            }
        }
    }

    private static func detail(of error: CleanupError) -> String? {
        switch error {
        case .inUse(_, let holder):
            return InUseGate.isUnverified(holder: holder) ? nil : RunningAppSkipSummary.appName(forHolder: holder) ?? holder
        case .holdsUserWork(_, let work): return work.reason
        case .holdsReportOnly(_, let note): return note.name
        case .versionKept(_, let reason): return reason
        case .trashFailed(_, let error): return error.localizedDescription
        case .permanentDeleteFailed(_, let error, _): return error.localizedDescription
        default: return nil
        }
    }
}
