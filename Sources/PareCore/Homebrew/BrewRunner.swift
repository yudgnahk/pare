import Foundation

public enum BrewError: Error, LocalizedError {
    case notInstalled
    case failed(exitCode: Int32, stderr: String)
    case unreadableOutput

    public var errorDescription: String? {
        switch self {
        case .notInstalled:
            return "Homebrew is not installed. Install it from https://brew.sh"
        case .failed(let code, let stderr):
            return stderr.isEmpty ? "brew exited with code \(code)" : "brew exited with code \(code): \(stderr)"
        case .unreadableOutput:
            return "Pare could not read Homebrew's answer."
        }
    }
}

/// Thin wrapper around the `brew` binary.
/// Detects the prefix, sets required env vars, and delegates subprocess
/// execution to an injected `ProcessRunning` (real `SystemProcessRunner`
/// by default; tests inject a stub).
public struct BrewRunner: Sendable {

    public static let shared = BrewRunner()

    /// Homebrew passes Ctrl-C on to curl, cp and installers; SIGTERM would leave them running.
    public static let systemRunner: any ProcessRunning = SystemProcessRunner(stopSignal: .interrupt, activity: .shared)

    public let brewPath: String?
    private let processRunner: any ProcessRunning

    public init(processRunner: any ProcessRunning = BrewRunner.systemRunner) {
        let detected: String?
        if FileManager.default.fileExists(atPath: "/opt/homebrew/bin/brew") {
            detected = "/opt/homebrew/bin/brew"
        } else if FileManager.default.fileExists(atPath: "/usr/local/bin/brew") {
            detected = "/usr/local/bin/brew"
        } else {
            detected = nil
        }
        self.init(brewPath: detected, processRunner: processRunner)
    }

    /// Test seam: explicit brew path (`nil` = treated as not installed) plus an
    /// injected process runner.
    public init(brewPath: String?, processRunner: any ProcessRunning = BrewRunner.systemRunner) {
        self.brewPath = brewPath
        self.processRunner = processRunner
    }

    public var isInstalled: Bool { brewPath != nil }

    /// Runs a brew subcommand and returns combined stdout output.
    /// Throws `BrewError.notInstalled` or `BrewError.failed` on non-zero exit.
    public func run(_ args: [String]) async throws -> String {
        guard let brewPath else { throw BrewError.notInstalled }

        let result = try await processRunner.run(
            executablePath: brewPath,
            arguments: args,
            environment: makeEnvironment()
        )
        guard result.exitCode == 0 else {
            throw BrewError.failed(exitCode: result.exitCode, stderr: result.standardError)
        }
        return result.standardOutput
    }

    /// Runs a brew subcommand and streams output lines as they arrive.
    /// Yields both stdout and stderr lines interleaved.
    public func stream(_ args: [String]) -> AsyncThrowingStream<String, Error> {
        guard let brewPath else {
            return AsyncThrowingStream { $0.finish(throwing: BrewError.notInstalled) }
        }
        let lines = processRunner.streamLines(executablePath: brewPath, arguments: args, environment: makeEnvironment())
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await line in lines {
                        continuation.yield(line.text)
                    }
                    continuation.finish()
                } catch let error as ProcessRunnerError {
                    switch error {
                    case .nonZeroExit(let code, _):
                        // stderr lines were already yielded inline; keep the
                        // historical empty-stderr error shape.
                        continuation.finish(throwing: BrewError.failed(exitCode: code, stderr: ""))
                    case .executableNotFound:
                        continuation.finish(throwing: BrewError.notInstalled)
                    }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            // Cancelling the consumer cancels the inner stream, which terminates brew.
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Private

    private func makeEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        // Otherwise cleanup/uninstall also remove "unneeded" formulae that no preview or dialog lists.
        env["HOMEBREW_NO_AUTOREMOVE"] = "1"
        env["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
        return env
    }
}
