import XCTest
@testable import PareCore

/// The "Fix glitches" actions against stubs: no real process is listed, stopped or started.
final class GlitchFixTests: XCTestCase {

    private static let quickTiming = GlitchFixTiming(checks: 3, interval: .zero, commandLimit: .seconds(30))
    private static let noMatch = ProcessResult(
        standardOutput: "", standardError: "No matching processes belonging to you were found\n", exitCode: 1
    )

    private func events(
        _ action: MaintenanceAction, _ stub: any ProcessRunning, _ processes: SequencedProcesses,
        timing: GlitchFixTiming = quickTiming
    ) async throws -> [MaintenanceEvent] {
        let runner = MaintenanceRunner(processRunner: stub, processes: processes, glitchTiming: timing)
        var collected: [MaintenanceEvent] = []
        for try await event in runner.run(action: action) { collected.append(event) }
        return collected
    }

    private func record(_ name: String, pid: Int32) -> ProcessRecord {
        ProcessRecord(
            id: ProcessID(pid: pid, startMicros: UInt64(pid)), parentPID: 1, kernelName: String(name.prefix(16)),
            executablePath: "/System/Library/CoreServices/\(name).app/Contents/MacOS/\(name)",
            footprintBytes: 0, residentBytes: 0, cpuTimeNanos: 0
        )
    }

    // MARK: - Commands

    func testEachRestartRunsExactlyItsCommand() async throws {
        let cases: [(action: MaintenanceAction, names: [String])] = [
            (MaintenanceCatalog.restartNotificationCenter, ["NotificationCenter"]),
            (MaintenanceCatalog.restartUniversalClipboard, ["useractivityd"]),
            (MaintenanceCatalog.restartInputMenu, ["TextInputMenuAgent", "TextInputSwitcher"]),
        ]
        for testCase in cases {
            let stub = StubProcessRunner()
            let before = testCase.names.map { record($0, pid: 10) }
            let after = testCase.names.map { record($0, pid: 20) }

            let collected = try await events(testCase.action, stub, SequencedProcesses([before, after]))

            XCTAssertEqual(
                stub.invocations, [.init(executablePath: "/usr/bin/killall", arguments: testCase.names)], testCase.action.id
            )
            XCTAssertEqual(collected.last, .finished(.done), testCase.action.id)
            XCTAssertEqual(
                testCase.action.detail, "Runs: /usr/bin/killall \(testCase.names.joined(separator: " "))",
                "The tooltip shows the command that runs"
            )
        }
    }

    func testQuickLookRunsBothCommandsInOrder() async throws {
        let stub = StubProcessRunner()

        let collected = try await events(MaintenanceCatalog.resetQuickLook, stub, SequencedProcesses([[]]))

        XCTAssertEqual(stub.invocations, [
            .init(executablePath: "/usr/bin/qlmanage", arguments: ["-r"]),
            .init(executablePath: "/usr/bin/qlmanage", arguments: ["-r", "cache"]),
        ])
        XCTAssertEqual(collected.last, .finished(.done))
        XCTAssertEqual(
            MaintenanceCatalog.resetQuickLook.detail,
            "Runs: /usr/bin/qlmanage -r, then /usr/bin/qlmanage -r cache. macOS makes the thumbnails again."
        )
    }

    // MARK: - Restart outcomes

    func testNothingRunningIsNothingDone() async throws {
        let cases: [(action: MaintenanceAction, reason: String)] = [
            (MaintenanceCatalog.restartNotificationCenter, "Notification Center is not running."),
            (MaintenanceCatalog.restartUniversalClipboard, "Universal Clipboard is not running."),
            (MaintenanceCatalog.restartInputMenu, "The input menu is not running."),
        ]
        for testCase in cases {
            let stub = StubProcessRunner(result: Self.noMatch)
            let collected = try await events(testCase.action, stub, SequencedProcesses([[]]))
            XCTAssertEqual(collected.last, .finished(.nothingDone(testCase.reason)))
        }
    }

    func testOneOfTwoNamesMissingIsStillDone() async throws {
        let processes = SequencedProcesses([[record("TextInputMenuAgent", pid: 10)], [record("TextInputMenuAgent", pid: 20)]])

        let collected = try await events(MaintenanceCatalog.restartInputMenu, StubProcessRunner(), processes)

        XCTAssertEqual(collected.last, .finished(.done))
    }

    func testDoneWaitsForTheNewProcess() async throws {
        let processes = SequencedProcesses([
            [record("NotificationCenter", pid: 10)], [], [record("NotificationCenter", pid: 20)],
        ])

        let collected = try await events(MaintenanceCatalog.restartNotificationCenter, StubProcessRunner(), processes)

        XCTAssertEqual(collected.last, .finished(.done))
        XCTAssertEqual(processes.listings, 3)
    }

    func testAKeptAliveProcessThatStaysAwayIsPartlyDone() async throws {
        let processes = SequencedProcesses([[record("NotificationCenter", pid: 10)], [record("Finder", pid: 30)]])

        let collected = try await events(MaintenanceCatalog.restartNotificationCenter, StubProcessRunner(), processes)

        XCTAssertEqual(collected.last, .finished(.partlyDone("macOS has not started it again yet.")))
        XCTAssertEqual(processes.listings, 4, "One listing before the command, then every check")
    }

    func testTheSameProcessStillRunningIsNotDone() async throws {
        for (action, name) in [
            (MaintenanceCatalog.restartNotificationCenter, "NotificationCenter"),
            (MaintenanceCatalog.restartUniversalClipboard, "useractivityd"),
        ] {
            let collected = try await events(action, StubProcessRunner(), SequencedProcesses([[record(name, pid: 10)]]))
            XCTAssertEqual(collected.last, .finished(.partlyDone("It has not quit yet.")), name)
        }
    }

    func testAnOnDemandProcessThatStaysAwayIsStopped() async throws {
        let clipboard = try await events(
            MaintenanceCatalog.restartUniversalClipboard, StubProcessRunner(),
            SequencedProcesses([[record("useractivityd", pid: 10)], []])
        )
        XCTAssertEqual(clipboard.last, .finished(.stopped("macOS starts Universal Clipboard when it is next needed.")))

        let both = [record("TextInputMenuAgent", pid: 10), record("TextInputSwitcher", pid: 11)]
        let switcherAway = try await events(
            MaintenanceCatalog.restartInputMenu, StubProcessRunner(),
            SequencedProcesses([both, [record("TextInputMenuAgent", pid: 20)]])
        )
        XCTAssertEqual(switcherAway.last, .finished(.stopped("macOS starts the input switcher when it is next needed.")))

        let menuAway = try await events(
            MaintenanceCatalog.restartInputMenu, StubProcessRunner(),
            SequencedProcesses([both, [record("TextInputSwitcher", pid: 21)]])
        )
        XCTAssertEqual(menuAway.last, .finished(.partlyDone("macOS has not started it again yet.")))
    }

    func testAnUnreadableProcessListIsNeverDone() async throws {
        let running = [record("NotificationCenter", pid: 10)]
        for steps in [[nil, running], [running, nil], [[], running]] as [[[ProcessRecord]?]] {
            let collected = try await events(
                MaintenanceCatalog.restartNotificationCenter, StubProcessRunner(), SequencedProcesses(steps)
            )
            XCTAssertEqual(collected.last, .finished(.partlyDone("Pare can't tell if it started again.")))
        }
    }

    func testAnotherKillallFailureIsReported() async {
        let stub = StubProcessRunner(result: ProcessResult(
            standardOutput: "", standardError: "killall: warning: kill -TERM 10: Operation not permitted\n", exitCode: 1
        ))
        do {
            _ = try await events(
                MaintenanceCatalog.restartNotificationCenter, stub, SequencedProcesses([[record("NotificationCenter", pid: 10)]])
            )
            XCTFail("Expected MaintenanceError.nonZeroExit")
        } catch let MaintenanceError.nonZeroExit(code, stderr) {
            XCTAssertEqual(code, 1)
            XCTAssertEqual(stderr, "killall: warning: kill -TERM 10: Operation not permitted")
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    // MARK: - Quick Look outcomes

    func testAFailedQuickLookResetStopsBeforeTheThumbnails() async {
        let stub = QuickLookRunner(exitCodes: ["-r": 1, "-r cache": 0])
        do {
            _ = try await events(MaintenanceCatalog.resetQuickLook, stub, SequencedProcesses([[]]))
            XCTFail("Expected MaintenanceError.nonZeroExit")
        } catch let MaintenanceError.nonZeroExit(code, _) {
            XCTAssertEqual(code, 1)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(stub.commands, ["-r"])
    }

    func testKeptThumbnailsArePartlyDone() async throws {
        let stub = QuickLookRunner(exitCodes: ["-r": 0, "-r cache": 1])

        let collected = try await events(MaintenanceCatalog.resetQuickLook, stub, SequencedProcesses([[]]))

        XCTAssertEqual(stub.commands, ["-r", "-r cache"])
        XCTAssertEqual(collected.last, .finished(.partlyDone("The thumbnail cache was not cleared.")))
    }

    func testAStuckCommandIsStopped() async {
        let timing = GlitchFixTiming(checks: 1, interval: .zero, commandLimit: .milliseconds(20))
        do {
            _ = try await events(MaintenanceCatalog.resetQuickLook, StuckRunner(), SequencedProcesses([[]]), timing: timing)
            XCTFail("Expected MaintenanceError.timedOut")
        } catch let MaintenanceError.timedOut(command) {
            XCTAssertEqual(command, "/usr/bin/qlmanage -r")
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}

/// One listing per step, the last one repeated; nil is a list that can't be read.
final class SequencedProcesses: ProcessSnapshotProviding, @unchecked Sendable {
    private let lock = NSLock()
    private let steps: [[ProcessRecord]?]
    private var count = 0

    init(_ steps: [[ProcessRecord]?]) {
        self.steps = steps
    }

    var listings: Int { lock.withLock { count } }

    func listProcesses() throws -> [ProcessRecord] {
        let step = lock.withLock { () -> [ProcessRecord]? in
            defer { count += 1 }
            return steps[min(count, steps.count - 1)]
        }
        guard let step else { throw ProcessSnapshotError.listingFailed(errno: 1) }
        return step
    }

    func arguments(of pid: Int32) -> [String]? {
        XCTFail("Maintenance must not read process arguments")
        return nil
    }
}

/// Answers `qlmanage` by its arguments.
private final class QuickLookRunner: ProcessRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    private let exitCodes: [String: Int32]

    init(exitCodes: [String: Int32]) {
        self.exitCodes = exitCodes
    }

    var commands: [String] { lock.withLock { recorded } }

    func run(executablePath: String, arguments: [String], environment: [String: String]?) async throws -> ProcessResult {
        let command = arguments.joined(separator: " ")
        lock.withLock { recorded.append(command) }
        return ProcessResult(standardOutput: "", standardError: "", exitCode: exitCodes[command] ?? 0)
    }

    func streamLines(
        executablePath: String, arguments: [String], environment: [String: String]?
    ) -> AsyncThrowingStream<ProcessOutputLine, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

/// Ends only when cancelled, with the exit code of a child stopped by SIGTERM.
private struct StuckRunner: ProcessRunning {
    func run(executablePath: String, arguments: [String], environment: [String: String]?) async throws -> ProcessResult {
        try? await Task.sleep(for: .seconds(60))
        return ProcessResult(standardOutput: "", standardError: "", exitCode: 15)
    }

    func streamLines(
        executablePath: String, arguments: [String], environment: [String: String]?
    ) -> AsyncThrowingStream<ProcessOutputLine, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}
