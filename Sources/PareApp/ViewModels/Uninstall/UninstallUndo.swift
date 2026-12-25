import Foundation
import PareCore

/// What one undo record gave back.
enum RecordRestore: Equatable, Sendable {
    case report(RestoreReport)
    /// By its own marks, nothing of the record is in the Trash any more.
    case nothingLeft
    case unreadable
}

/// Restores one record through History; `onlyPaths` narrows a second try to what can still work.
typealias RecordRestorer = @MainActor (_ id: UUID, _ onlyPaths: Set<String>?) async -> RecordRestore

/// How the Undo of one record went, over every try.
struct RecordUndo: Equatable, Sendable {
    var restoredPaths: [String] = []
    var failures: [RestoreFailure] = []
    var isUnreadable = false
    var recordSaveFailed = false
    var restoredAgents = 0
}

/// One undo record written by an uninstall task.
struct UninstallRecord: Equatable, Sendable, Identifiable {
    let id: UUID
    /// The bundle path, as in `InstalledApp.id`.
    let appID: String
    let itemCount: Int
    var undo: RecordUndo? = nil

    /// True until an Undo has tried it, and after that while a failure can still be retried.
    var canUndo: Bool {
        guard let undo else { return true }
        return undo.isUnreadable || undo.failures.contains(where: \.canRetry)
    }

    /// Nil means everything the record still holds.
    var retryPaths: Set<String>? {
        guard let undo, !undo.isUnreadable else { return nil }
        return Set(undo.failures.filter(\.canRetry).map(\.path))
    }

    var restoredCount: Int { undo?.restoredPaths.count ?? 0 }

    /// An unreadable record counts every item it should hold.
    var failedCount: Int {
        guard let undo else { return 0 }
        return undo.isUnreadable ? max(itemCount - restoredCount, 1) : undo.failures.count
    }

    var isAppBack: Bool { undo?.restoredPaths.contains(appID) == true }

    /// A second try replaces only the failures it took on.
    func receiving(_ restore: RecordRestore) -> UninstallRecord {
        let before = undo ?? RecordUndo()
        let settled = before.failures.filter { !$0.canRetry }
        switch restore {
        case .unreadable:
            return with(RecordUndo(
                restoredPaths: before.restoredPaths, failures: before.failures, isUnreadable: true,
                recordSaveFailed: before.recordSaveFailed, restoredAgents: before.restoredAgents
            ))
        case .nothingLeft:
            return with(RecordUndo(
                restoredPaths: before.restoredPaths, failures: settled,
                recordSaveFailed: before.recordSaveFailed, restoredAgents: before.restoredAgents
            ))
        case .report(let report):
            let tried = Set(report.failures.map(\.path))
            return with(RecordUndo(
                restoredPaths: before.restoredPaths + report.restoredPaths.filter { !before.restoredPaths.contains($0) },
                failures: settled.filter { !tried.contains($0.path) } + report.failures,
                recordSaveFailed: before.recordSaveFailed || report.recordSaveFailed,
                restoredAgents: before.restoredAgents + report.restoredAgentCount
            ))
        }
    }

    private func with(_ undo: RecordUndo) -> UninstallRecord {
        UninstallRecord(id: id, appID: appID, itemCount: itemCount, undo: undo)
    }
}

/// How an Undo went, for the whole task or for one app; pure, so each text can be tested.
struct UninstallUndoSummary: Equatable, Sendable {
    static let unreadable = "Its undo record can't be read. Try History."
    static let agentNote = "Background items start again at your next login."

    let restored: Int
    let failed: Int
    let failures: [RestoreFailure]
    let hasUnreadableRecord: Bool
    let recordSaveFailed: Bool
    let restoredAgents: Int

    /// Nil until every record of the list has been through an Undo: a newer uninstall is the news then.
    init?(_ records: [UninstallRecord]) {
        let undone = records.compactMap(\.undo)
        guard !records.isEmpty, undone.count == records.count else { return nil }
        restored = records.reduce(0) { $0 + $1.restoredCount }
        failed = records.reduce(0) { $0 + $1.failedCount }
        failures = undone.flatMap(\.failures)
        hasUnreadableRecord = undone.contains(where: \.isUnreadable)
        recordSaveFailed = undone.contains(where: \.recordSaveFailed)
        restoredAgents = undone.reduce(0) { $0 + $1.restoredAgents }
    }

    var isComplete: Bool { failed == 0 }

    var title: String {
        guard failed > 0 else { return "Put back \(restored) item\(restored == 1 ? "" : "s")" }
        return "Put back \(restored) of \(restored + failed)"
    }

    /// The same words on an app's row, without the count when all of it is back.
    var rowText: String {
        if hasUnreadableRecord, restored == 0 { return Self.unreadable }
        return isComplete ? "Put back" : title
    }

    /// Line under the title of the Result.
    var facts: String {
        let stayed = failed > 0 ? "\(failed) item\(failed == 1 ? " was" : "s were") not put back." : nil
        let lines = [
            stayed, restoredAgents > 0 ? Self.agentNote : nil, recordSaveFailed ? RestoreReport.saveFailed : nil,
        ].compactMap { $0 }
        return lines.isEmpty ? "Everything is back where it was." : lines.joined(separator: " ")
    }
}
