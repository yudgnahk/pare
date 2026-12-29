import Foundation
import PareCore

/// Answers each brew command from a closure and records what was asked; a nil answer hangs until brew is stopped.
final class ScriptedBrew: ProcessRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [[String]] = []
    private var open: [AsyncThrowingStream<ProcessOutputLine, Error>.Continuation] = []
    private let answer: @Sendable ([String]) -> ProcessResult?

    var commands: [[String]] { lock.withLock { recorded } }

    init(answer: @escaping @Sendable ([String]) -> ProcessResult?) {
        self.answer = answer
    }

    var runner: BrewRunner { BrewRunner(brewPath: "/fake/bin/brew", processRunner: self) }

    static func ok(_ output: String) -> ProcessResult {
        ProcessResult(standardOutput: output, standardError: "", exitCode: 0)
    }

    /// First line of a real `brew --version`.
    static let version = ok("Homebrew 7.0.22\n")

    static let emptyInfo = info(casks: [])

    /// `brew info --json=v2 --installed` for casks that installed no app.
    static func info(casks: [String]) -> ProcessResult {
        let items = casks.map { #"{"token": "\#($0)", "version": "2.0", "installed": "2.0", "auto_updates": null, "artifacts": []}"# }
        return ok(#"{"formulae": [], "casks": [\#(items.joined(separator: ", "))]}"#)
    }

    /// `brew outdated --json=v2` as Homebrew 7 prints it.
    static func outdated(casks: [String]) -> ProcessResult {
        let items = casks.map {
            #"{"name": "\#($0)", "installed_versions": ["1.0"], "current_version": "2.0", "pinned": false, "pinned_version": null}"#
        }.joined(separator: ", ")
        return ok(#"{"formulae": [], "casks": [\#(items)]}"#)
    }

    private func respond(to arguments: [String]) -> ProcessResult? {
        lock.withLock { recorded.append(arguments) }
        return answer(arguments)
    }

    func run(executablePath: String, arguments: [String], environment: [String: String]?) async throws -> ProcessResult {
        guard let result = respond(to: arguments) else {
            try await Task.sleep(nanoseconds: 60_000_000_000)
            return Self.ok("")
        }
        return result
    }

    func streamLines(
        executablePath: String, arguments: [String], environment: [String: String]?
    ) -> AsyncThrowingStream<ProcessOutputLine, Error> {
        let result = respond(to: arguments)
        return AsyncThrowingStream { continuation in
            guard let result else {
                lock.withLock { open.append(continuation) }
                return
            }
            result.standardOutput.split(separator: "\n").forEach { continuation.yield(.stdout(String($0))) }
            result.standardError.split(separator: "\n").forEach { continuation.yield(.stderr(String($0))) }
            continuation.finish(throwing: result.exitCode == 0
                ? nil : ProcessRunnerError.nonZeroExit(exitCode: result.exitCode, stderr: result.standardError))
        }
    }
}

extension CaskRecordReader {
    /// Homebrew still has what the list showed.
    static let unchanged = CaskRecordReader(cask: { $0 }, receipt: { _ in Data("receipt".utf8) })
}

/// The process list as a test needs it; nil is one that can't be read.
struct FixedProcessList: RunningExecutablesProviding {
    var paths: [String]? = []

    func runningExecutablePaths() async -> [String]? { paths }
}
