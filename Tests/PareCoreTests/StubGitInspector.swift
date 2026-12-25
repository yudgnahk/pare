import Foundation
@testable import PareCore

/// Answers every directory with one fixed status (nil = no answer) and records each call.
final class StubGitInspector: GitArtifactInspecting, @unchecked Sendable {
    private let status: GitArtifactStatus?
    private let statusesByPath: [String: GitArtifactStatus]
    private let lock = NSLock()
    private var recorded: [[String]] = []

    /// `statusesByPath` answers for single folders; every other folder gets `status`.
    init(status: GitArtifactStatus?, statusesByPath: [String: GitArtifactStatus] = [:]) {
        self.status = status
        self.statusesByPath = statusesByPath
    }

    var calls: [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func statuses(for directories: [URL]) async -> [String: GitArtifactStatus] {
        lock.lock()
        recorded.append(directories.map(\.path))
        lock.unlock()
        let answers = directories.compactMap { directory in
            (statusesByPath[directory.path] ?? status).map { (directory.path, $0) }
        }
        return Dictionary(answers, uniquingKeysWith: { first, _ in first })
    }
}
