import Foundation

/// Runs subprocesses with `Foundation.Process`.
// Pipes drain on DispatchQueue and exit comes from `terminationHandler`: blocking calls would starve Swift's
// cooperative threads. stdin is null, or the child takes the terminal and swallows the app's keystrokes.
public struct SystemProcessRunner: ProcessRunning {

    /// How a cancelled child is asked to stop.
    enum StopSignal {
        case terminate
        /// Ctrl-C for the whole process group.
        case interrupt
    }

    private let stopSignal: StopSignal
    private let activity: HomebrewActivity?

    public init() {
        self.init(stopSignal: .terminate, activity: nil)
    }

    init(stopSignal: StopSignal, activity: HomebrewActivity?) {
        self.stopSignal = stopSignal
        self.activity = activity
    }

    /// A child ready to launch, with null stdin and a pipe on each output.
    private static func makeProcess(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?
    ) -> (process: Process, stdout: Pipe, stderr: Pipe) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }
        process.standardInput = FileHandle.nullDevice

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        return (process, stdout, stderr)
    }

    // MARK: - Run to completion

    public func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?
    ) async throws -> ProcessResult {
        let handle = CancellableProcess(stopSignal: stopSignal)
        return try await withTaskCancellationHandler {
            try await runToCompletion(executablePath: executablePath, arguments: arguments,
                                      environment: environment, handle: handle)
        } onCancel: {
            handle.cancel()
        }
    }

    private func runToCompletion(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        handle: CancellableProcess
    ) async throws -> ProcessResult {
        try await withCheckedThrowingContinuation { continuation in
            let (process, stdoutPipe, stderrPipe) = Self.makeProcess(
                executablePath: executablePath, arguments: arguments, environment: environment
            )

            // The handler exists before launch, so a child that exits at once is not missed; the group makes it wait
            // for the pipe readers.
            let drainGroup = DispatchGroup()
            let stdoutBuffer = LockedDataBuffer()
            let stderrBuffer = LockedDataBuffer()
            drainGroup.enter()
            let activityID = activity?.beginCommand(arguments: arguments, stop: handle.cancel)

            process.terminationHandler = { [activity] proc in
                activityID.map { activity?.end($0) }
                drainGroup.wait()
                continuation.resume(returning: ProcessResult(
                    standardOutput: String(decoding: stdoutBuffer.data, as: UTF8.self),
                    standardError: String(decoding: stderrBuffer.data, as: UTF8.self),
                    exitCode: proc.terminationStatus
                ))
            }

            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                activityID.map { activity?.end($0) }
                drainGroup.leave()
                continuation.resume(throwing: error)
                return
            }
            handle.attach(process)

            // Drain both pipes on background OS threads (not the cooperative pool).
            drainGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                stdoutBuffer.append(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
                drainGroup.leave()
            }

            drainGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                stderrBuffer.append(stderrPipe.fileHandleForReading.readDataToEndOfFile())
                drainGroup.leave()
            }
            drainGroup.leave()
        }
    }

    // MARK: - Streaming

    public func streamLines(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?
    ) -> AsyncThrowingStream<ProcessOutputLine, Error> {
        // Registered before the launch, so a stop in between is neither lost nor missed by whoever waits.
        let handle = CancellableProcess(stopSignal: stopSignal)
        let activityID = activity?.beginCommand(arguments: arguments, stop: handle.cancel)
        let ended: @Sendable () -> Void = { [activity] in activityID.map { activity?.end($0) } }
        return AsyncThrowingStream { continuation in
            // A consumer that stops listening (cancelled, timed out) must not leave the child running.
            continuation.onTermination = { _ in handle.cancel() }
            Task {
                guard !handle.isCancelled else {
                    ended()
                    continuation.finish(throwing: CancellationError())
                    return
                }
                guard FileManager.default.fileExists(atPath: executablePath) else {
                    ended()
                    continuation.finish(throwing: ProcessRunnerError.executableNotFound(executablePath))
                    return
                }

                let (process, stdoutPipe, stderrPipe) = Self.makeProcess(
                    executablePath: executablePath, arguments: arguments, environment: environment
                )

                process.terminationHandler = { _ in ended() }
                do { try process.run() } catch {
                    ended()
                    continuation.finish(throwing: error)
                    return
                }
                handle.attach(process)

                // Collect stderr text so a non-zero exit can report it even when
                // callers ignore the interleaved `.stderr` lines.
                let stderrBuffer = LockedTextBuffer()

                await withTaskGroup(of: Void.self) { group in
                    group.addTask {
                        await PipeLineReader.readLines(from: stdoutPipe) { continuation.yield(.stdout($0)) }
                    }
                    group.addTask {
                        await PipeLineReader.readLines(from: stderrPipe) { line in
                            stderrBuffer.append(line + "\n")
                            continuation.yield(.stderr(line))
                        }
                    }
                }

                process.waitUntilExit()
                let status = process.terminationStatus
                if status != 0 {
                    let errText = stderrBuffer.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.finish(throwing: ProcessRunnerError.nonZeroExit(exitCode: status, stderr: errText))
                } else {
                    continuation.finish()
                }
            }
        }
    }
}

// MARK: - Cancellation

/// Stops a child once cancelled, whether cancellation arrives before or after launch.
private final class CancellableProcess: @unchecked Sendable {
    private let stopSignal: SystemProcessRunner.StopSignal
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    init(stopSignal: SystemProcessRunner.StopSignal) {
        self.stopSignal = stopSignal
    }

    var isCancelled: Bool { lock.withLock { cancelled } }

    func attach(_ process: Process) {
        let stopNow = lock.withLock { () -> Bool in
            self.process = process
            return cancelled
        }
        if stopNow { stop(process) }
    }

    /// Once only: a second Ctrl-C would cut short Homebrew's own cleanup.
    @Sendable func cancel() {
        let target = lock.withLock { () -> Process? in
            guard !cancelled else { return nil }
            cancelled = true
            return process
        }
        if let target { stop(target) }
    }

    private func stop(_ process: Process) {
        guard process.isRunning else { return }
        switch stopSignal {
        case .terminate:
            process.terminate()
        case .interrupt:
            // Foundation makes the child a group leader, so this reaches its helpers as well.
            if kill(-process.processIdentifier, SIGINT) != 0 { process.interrupt() }
        }
    }
}

// MARK: - Locked buffers

/// Thread-safe byte buffer for draining subprocess pipes across DispatchQueue threads.
private final class LockedDataBuffer: @unchecked Sendable {
    private var _data = Data()
    private let lock = NSLock()

    func append(_ d: Data) {
        lock.withLock { _data.append(d) }
    }

    var data: Data {
        lock.withLock { _data }
    }
}

/// Thread-safe text buffer for collecting stderr across concurrent readers.
private final class LockedTextBuffer: @unchecked Sendable {
    private var _text = ""
    private let lock = NSLock()

    func append(_ s: String) {
        lock.withLock { _text += s }
    }

    var text: String {
        lock.withLock { _text }
    }
}
