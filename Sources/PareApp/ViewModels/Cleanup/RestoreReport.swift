import Foundation
import PareCore

/// What a restore left behind, in words: which items stayed and why.
struct RestoreReport: Equatable, Sendable {
    static let saveFailed = "History could not be saved."
    static let agentNote = "Starts again at your next login."
    private static let listedFailures = 3

    let restoredCount: Int
    /// Original paths that are back.
    let restoredPaths: [String]
    let failures: [RestoreFailure]
    let recordSaveFailed: Bool
    private let messageByPath: [String: String]
    /// macOS loads these at login, so putting the file back does not start them.
    private let restoredAgents: Set<String>

    init(result: RestoreResult) {
        restoredCount = result.restored.count
        restoredPaths = result.restored
        failures = result.failed
        recordSaveFailed = result.recordSaveError != nil
        messageByPath = Dictionary(failures.map { ($0.path, $0.message) }, uniquingKeysWith: { first, _ in first })
        restoredAgents = Set(result.restored.filter { path in
            let url = URL(fileURLWithPath: path)
            return url.pathExtension == "plist" && url.deletingLastPathComponent().lastPathComponent == "LaunchAgents"
        })
    }

    var title: String { CleanupProgressText.undone(restored: restoredCount, failed: failures.count) }

    /// Lines under the title after an Undo; nil when everything is back and recorded.
    var detail: String? {
        let listed = failures.prefix(Self.listedFailures).map { failure in
            "\((failure.path as NSString).lastPathComponent): \(failure.message)"
        }
        let more = failures.count - listed.count
        let lines = listed + (more > 0 ? ["\(more) more in History."] : []) + (recordSaveFailed ? [Self.saveFailed] : [])
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    var restoredAgentCount: Int { restoredAgents.count }

    func message(for item: CleanupItem) -> String? { messageByPath[item.originalPath] }

    func note(for item: CleanupItem) -> String? { restoredAgents.contains(item.originalPath) ? Self.agentNote : nil }
}
