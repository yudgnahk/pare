import Foundation

/// The thing inside a folder that Pare only reports, and that keeps the whole folder.
public struct ReportOnlyNote: Sendable, Equatable {
    public let name: String
    public let isFile: Bool

    public init(name: String, isFile: Bool) {
        self.name = name
        self.isFile = isFile
    }

    /// `Holds a file Pare only reports: dump.sql`
    public var text: String { "Holds \(isFile ? "a file" : "an item") Pare only reports: \(name)" }

    /// The same reason for one or many folders, in a Review's and a Result's lines.
    public static let groupText = "holds items Pare only reports"
}

/// Which folders hold a report-only finding of one scan; built once, then one lookup per item.
public struct ReportOnlyHolders: Sendable {
    public static let none = ReportOnlyHolders(findings: [])

    /// Canonical path key of every folder above a report-only finding; the first finding names it.
    private let notes: [String: ReportOnlyNote]

    /// `findings` is the whole scan, report-only findings included.
    public init(findings: [ScanFinding]) {
        var notes: [String: ReportOnlyNote] = [:]
        for finding in findings where finding.keepsFoldersAround {
            let url = ScanPolicy.canonicalPathURL(URL(fileURLWithPath: finding.path))
            let note = ReportOnlyNote(name: url.lastPathComponent, isFile: finding.diagnosticKind?.isAlwaysFile ?? false)
            // Starts above the finding: a note on the folder itself, such as npm's on `node_modules`, does not hold it.
            var folder = url.deletingLastPathComponent()
            while folder.path != "/", notes[folder.path.lowercased()] == nil {
                notes[folder.path.lowercased()] = note
                folder = folder.deletingLastPathComponent()
            }
        }
        self.notes = notes
    }

    /// Nil when the folder holds none; an equal path is not inside.
    public func note(inFolder path: String) -> ReportOnlyNote? {
        notes.isEmpty ? nil : notes[ScanPolicy.canonicalPathKey(path)]
    }
}

extension ScanFinding {
    /// Set on a folder the scan holds back for what is inside it.
    public var reportOnlyInside: ReportOnlyNote? {
        annotations.lazy.compactMap { annotation -> ReportOnlyNote? in
            if case .holdsReportOnly(let note) = annotation { return note }
            return nil
        }.first
    }

    /// The finding held back for `note`: size only, so nothing ticks, counts or cleans it.
    func held(for note: ReportOnlyNote) -> ScanFinding {
        copy(riskLevel: .advanced, reason: "\(reason) \(note.text)", annotations: annotations + [.holdsReportOnly(note)])
    }

    fileprivate var diagnosticKind: DiagnosticKind? {
        annotations.lazy.compactMap { annotation -> DiagnosticKind? in
            if case .brief(let brief) = annotation { return brief.kind }
            return nil
        }.first
    }

    /// True for a report-only finding a folder must not be cleaned around; unknown kinds count.
    fileprivate var keepsFoldersAround: Bool {
        guard riskLevel == .advanced || category == .diagnostics else { return false }
        // A held folder is named after what is inside it, and some notes carry a label instead of a path.
        guard reportOnlyInside == nil, path.hasPrefix("/") else { return false }
        return category != .diagnostics || (diagnosticKind?.marksSomethingToKeep ?? true)
    }
}

extension DiagnosticKind {
    /// Whether the note is about something the user may want, not about the state of the Mac or a cache to rebuild.
    var marksSomethingToKeep: Bool {
        switch self {
        case .largeFiles, .oldDownloadArchives, .partialDownloads, .vmDiskImages, .androidEmulatorImages, .aiModelWeights,
             .staleDotFolders, .goToolchains, .iCloudStuckUploads, .launchdRestartLoop:
            return true
        case .memoryPressure, .dockerMemory, .deletedOpenFiles, .swapUsage, .tinyFileQueue, .browserOldVersions,
             .npmDuplicateDependencies:
            return false
        }
    }

    var isAlwaysFile: Bool { self == .largeFiles || self == .oldDownloadArchives }
}
