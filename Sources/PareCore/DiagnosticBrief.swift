import Foundation

/// Whether a diagnostic is a problem one action fixes, or space only the user can remove.
public enum DiagnosticTier: Sendable, Equatable {
    case fixNow
    case yoursToRemove
}

/// The rule a diagnostic came from. Case order is the fixed order of rows without a size.
public enum DiagnosticKind: String, Sendable, Equatable, CaseIterable {
    case iCloudStuckUploads
    case memoryPressure
    case launchdRestartLoop
    case dockerMemory
    case deletedOpenFiles
    case swapUsage
    case tinyFileQueue
    case browserOldVersions
    case partialDownloads
    case vmDiskImages
    case androidEmulatorImages
    case largeFiles
    case oldDownloadArchives
    case aiModelWeights
    case staleDotFolders
    case goToolchains
    case npmDuplicateDependencies

    public var tier: DiagnosticTier { groupTitle == nil ? .fixNow : .yoursToRemove }

    /// Position among rows without a size, and among groups of equal size.
    public var order: Int { Self.allCases.firstIndex(of: self) ?? Self.allCases.count }

    /// The group's title on the detail screen; nil for a fix-now kind.
    public var groupTitle: String? {
        switch self {
        case .vmDiskImages: return "Virtual machines"
        case .androidEmulatorImages: return "Android emulators"
        case .largeFiles: return "Large files"
        case .oldDownloadArchives: return "Old archives in Downloads"
        case .aiModelWeights: return "AI models"
        case .staleDotFolders: return "Unused dot folders"
        case .goToolchains: return "Go toolchains"
        case .npmDuplicateDependencies: return "npm projects"
        case .iCloudStuckUploads, .memoryPressure, .launchdRestartLoop, .dockerMemory, .deletedOpenFiles, .swapUsage,
             .tinyFileQueue, .browserOldVersions, .partialDownloads:
            return nil
        }
    }

    /// Title of the one row that stands for `count` findings; nil keeps the largest finding's title.
    func foldedTitle(count: Int) -> String? {
        switch self {
        case .partialDownloads: return "\(count) unfinished downloads"
        case .browserOldVersions: return "Reopen \(count) browsers to finish updates"
        case .tinyFileQueue: return "\(count) apps have stuck file queues"
        case .launchdRestartLoop: return "\(count) launch agents keep restarting"
        case .deletedOpenFiles: return "Restart \(count) apps to free space"
        default: return nil
        }
    }
}

/// The short form of one diagnostic: what to do, one fact, and the sentence kept for the detail screen.
public struct DiagnosticBrief: Sendable, Equatable {
    public let kind: DiagnosticKind
    public let title: String
    /// A size, count or age; nil when there is none worth a column.
    public let fact: String?
    /// Detail screen only; nil falls back to the finding's explain-only action.
    public let secondLine: String?
    /// A short label beside the title, such as "Database dump".
    public let tag: String?

    public init(kind: DiagnosticKind, title: String, fact: String? = nil, secondLine: String? = nil, tag: String? = nil) {
        self.kind = kind
        self.title = title
        self.fact = fact
        self.secondLine = secondLine
        self.tag = tag
    }

    /// "520 MB · 9 days"; a size that stopped early reads "≥ 520 MB".
    public static func sizeFact(bytes: Int64, isComplete: Bool = true, then extra: String? = nil) -> String {
        let size = ScanReportPresenter.formatFindingSize(bytes: bytes, isComplete: isComplete)
        return extra.map { "\(size) · \($0)" } ?? size
    }

    public static func days(_ count: Int) -> String {
        count == 1 ? "1 day" : "\(count) days"
    }
}

/// Builds the commands a diagnostic offers to copy. Names come from the disk, so they are checked first.
public enum DiagnosticCommand {
    /// True when `name` is one plain shell word: letters, digits, `.`, `_`, `-`, and `/` when allowed.
    public static func isShellSafe(_ name: String, allowingSlash: Bool = false) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("-") else { return false }
        return name.unicodeScalars.allSatisfy { scalar in
            switch scalar {
            case "a"..."z", "A"..."Z", "0"..."9", ".", "_", "-": return true
            case "/": return allowingSlash
            default: return false
            }
        }
    }

    /// `prefix` followed by `name`, or nil when the name is not safe to paste into a shell.
    public static func make(_ prefix: String, name: String, allowingSlash: Bool = false) -> String? {
        isShellSafe(name, allowingSlash: allowingSlash) ? "\(prefix) \(name)" : nil
    }
}
