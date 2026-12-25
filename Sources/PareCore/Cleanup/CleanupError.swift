import Foundation

// MARK: - CleanupError

public enum CleanupError: Error, LocalizedError, Sendable {
    case unsafePath(String)
    /// The file is younger than the minimum-age threshold.
    case tooNew(String)
    /// The file is an ADVANCED-risk finding and must not be deleted directly.
    case advancedRiskBlocked(String)
    /// Site data, review-required caches, Xcode archives or installed tools (`ScanPolicy.requiresReview`) labelled `.safe` — only a `.review` finding may take it.
    case reviewRequired(String)
    /// Docker VM disk / volume data — never delete as a filesystem path.
    case dockerNeverDelete(String)
    /// A tool-managed working set (Go build/module cache) or protected app user data — never trash it.
    case workingSetProtected(String)
    case excludedByUser(String)
    /// The exclusion list exists but cannot be read, so nothing the user excluded can be recognised.
    case exclusionsUnreadable
    /// Search-index-sensitive path — cleaning would force Spotlight/media reindexing.
    case searchIndexProtected(String)
    /// File attributes could not be read — age gates fail closed.
    case attributesUnreadable(String)
    /// The undo transaction record could not be persisted before trashing.
    case undoRecordUnavailable(String)
    /// The file does not exist on disk when cleanup is attempted.
    case fileNotFound(String)
    /// The path goes through a symbolic link, which could redirect the Trash move to another item.
    case symbolicLinkBlocked(String)
    /// A folder that holds a report-only finding or a never-clean location, which would go to the Trash with it.
    case holdsProtectedContent(String)
    /// A folder that holds a report-only finding of the scan the clean was reviewed from.
    case holdsReportOnly(String, ReportOnlyNote)
    /// A folder that is rebuilt by a tool, but holds something of the user's own that is not.
    case holdsUserWork(String, UserWorkInFolder)
    /// The walk hit its entry or time limit, so nobody knows whether the folder holds protected content.
    case tooLargeToCheck(String)
    /// Something inside a folder could not be read, so it cannot be checked or fully deleted.
    case contentsUnreadable(String)
    /// A `build`/`dist`/`target` folder git does not report as ignored and untracked.
    case notGitIgnored(String)
    /// Git gave no answer about a folder that needs one: missing, too old, timed out or rejecting the repository.
    case gitCheckFailed(String)
    /// The project beside a dependency folder was edited too recently for the free space there is.
    case projectActive(String)
    /// Nobody knows when that project was last edited: out of time, too many files or unreadable.
    case projectActivityUnknown(String)
    case trashFailed(String, Error)
    /// A permanent delete threw; `mayBePartial` is false only when the item is known to be untouched.
    case permanentDeleteFailed(String, Error, mayBePartial: Bool)
    /// A volume is mounted at or inside the item, or the mount list was unreadable.
    case mountPointBlocked(String)
    case inUse(String, holder: String)
    /// An old version or device backup that must stay, with the reason its `ScanPolicy` gate gave.
    case versionKept(String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .unsafePath(let path):
            return "Path no longer passes safety policy: \(path)"
        case .tooNew(let path):
            return "File is too new to clean: \(path)"
        case .advancedRiskBlocked(let path):
            return "Skipped: ADVANCED item, size only: \(path)"
        case .reviewRequired(let path):
            if ScanPolicy.isReviewRequiredUserCacheFolder(URL(fileURLWithPath: path)) {
                return "Skipped: this folder needs review, not a safe cache: \(path)"
            }
            if ScanPolicy.holdsInstalledTools(URL(fileURLWithPath: path)) {
                return "Skipped: installed tools that may keep your data need review, not a safe cache: \(path)"
            }
            if ScanPolicy.isInXcodeArchives(URL(fileURLWithPath: path)) {
                return "Skipped: an Xcode archive may be your only copy of a build, so it needs review: \(path)"
            }
            return "Skipped: website data that needs review, not a safe cache: \(path)"
        case .dockerNeverDelete(let path):
            return "Docker VM disk/volume data blocked: \(path). Use docker system prune (never --volumes)."
        case .workingSetProtected(let path):
            if ScanPolicy.isProtectedUserDataPath(URL(fileURLWithPath: path)) {
                return "Skipped: app or iCloud data Pare never deletes: \(path)"
            }
            return "Skipped: Go cache, managed by Go: \(path)"
        case .excludedByUser(let path):
            return "Excluded by user: \(path)"
        case .exclusionsUnreadable:
            return "Pare couldn't read your exclusion list, so nothing was cleaned."
        case .searchIndexProtected(let path):
            return "Skipped: would force Spotlight reindexing: \(path)"
        case .attributesUnreadable(let path):
            return "Skipped: file info unreadable: \(path)"
        case .undoRecordUnavailable(let detail):
            return "Could not persist undo record — cleanup aborted (\(detail))"
        case .fileNotFound(let path):
            return "File not found: \(path)"
        case .symbolicLinkBlocked(let path):
            return "Skipped: path goes through a symbolic link: \(path)"
        case .holdsProtectedContent(let path):
            return "Skipped: this folder holds items Pare only reports or never deletes: \(path)"
        case .holdsReportOnly(let path, let note):
            return "Skipped: \(note.text) in \(path)"
        case .holdsUserWork(let path, let work):
            return "Kept (\(work.reason)): \(path)"
        case .tooLargeToCheck(let path):
            return "Skipped: this folder is too large to check safely: \(path)"
        case .contentsUnreadable(let path):
            return "Skipped: Pare can't read everything in this folder: \(path)"
        case .notGitIgnored(let path):
            return "Skipped: git does not ignore this folder, or tracks files inside it: \(path)"
        case .gitCheckFailed(let path):
            return "Skipped: Pare couldn't check this folder with git: \(path)"
        case .projectActive(let path):
            return "Skipped: this project was edited too recently: \(path)"
        case .projectActivityUnknown(let path):
            return "Skipped: Pare couldn't check this project for recent edits: \(path)"
        case .trashFailed(let path, let error):
            return "Failed to move to Trash: \(path) — \(error.localizedDescription)"
        case .permanentDeleteFailed(let path, let error, let mayBePartial):
            return mayBePartial
                ? "Permanent delete stopped before it finished; part of this item may already be gone: "
                    + "\(path) — \(error.localizedDescription)"
                : "Could not delete permanently, nothing was removed: \(path) — \(error.localizedDescription)"
        case .mountPointBlocked(let path):
            return "Skipped: a disk may be mounted here, so Pare won't delete it permanently: \(path)"
        case .inUse(let path, let holder):
            return "Skipped: in use by \(holder): \(path)"
        case .versionKept(let path, let reason):
            return "Kept (\(reason)): \(path)"
        }
    }
}

public struct CleanupSkippedItem: Sendable {
    public let path: String
    public let error: CleanupError

    /// Human-readable reason — kept for presentation and log output.
    public var reason: String { error.localizedDescription }

    public init(path: String, error: CleanupError) {
        self.path = path
        self.error = error
    }
}
