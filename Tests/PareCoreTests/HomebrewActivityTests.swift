import XCTest
@testable import PareCore

final class HomebrewActivityTests: XCTestCase {

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String] = []
        var entries: [String] { lock.withLock { stored } }
        func append(_ entry: String) { lock.withLock { stored.append(entry) } }
    }

    func testOnlyCommandsThatChangeSomethingCount() {
        let cases: [([String], Bool)] = [
            (["info", "--json=v2", "--installed"], false),
            (["outdated", "--json=v2", "--greedy"], false),
            (["cleanup", "-n"], false),
            (["--version"], false),
            (["cleanup"], true),
            (["upgrade", "--cask", "vlc"], true),
            (["update"], true),
        ]
        for (arguments, changes) in cases {
            let activity = HomebrewActivity()
            let id = activity.beginCommand(arguments: arguments) {}
            XCTAssertEqual(activity.isChanging, changes, "\(arguments)")
            activity.end(id)
            XCTAssertFalse(activity.isChanging, "\(arguments)")
        }
    }

    func testStopAllStopsOperationsBeforeTheirCommands() {
        let activity = HomebrewActivity()
        let log = Log()
        _ = activity.beginCommand(arguments: ["upgrade"]) { log.append("command") }
        _ = activity.beginOperation { log.append("operation") }

        activity.stopAll()

        XCTAssertEqual(log.entries, ["operation", "command"])
    }

    func testWaitingForCommandsIgnoresTheOperationAroundThem() async {
        let activity = HomebrewActivity()
        let operation = activity.beginOperation {}

        let commandsEnded = await activity.waitForCommands(seconds: 5)
        XCTAssertTrue(commandsEnded)
        let isQuiet = await activity.waitUntilQuiet(seconds: 0.1)
        XCTAssertFalse(isQuiet)

        activity.end(operation)
        let isQuietNow = await activity.waitUntilQuiet(seconds: 5)
        XCTAssertTrue(isQuietNow)
    }

    func testAnOperationHoldingAnAppCountsAsWorkUntilItEnds() async {
        let activity = HomebrewActivity()
        let log = Log()
        _ = activity.beginCommand(arguments: ["uninstall"]) { log.append("command") }
        XCTAssertFalse(activity.isHoldingApp)
        let leaving = activity.beginOperation(holdsApp: true) { log.append("leave") }
        XCTAssertTrue(activity.isHoldingApp)

        activity.stopAll()
        XCTAssertEqual(log.entries, ["leave", "command"])
        let isQuiet = await activity.waitUntilQuiet(seconds: 0.1)
        XCTAssertFalse(isQuiet)

        activity.end(leaving)
        XCTAssertFalse(activity.isHoldingApp)
    }

    /// Stop must reach the helper brew started, not only brew: here the shell's `sleep`.
    func testInterruptStopsAStreamingChildAndItsHelper() async throws {
        let activity = HomebrewActivity()
        let runner = SystemProcessRunner(stopSignal: .interrupt, activity: activity)
        let log = Log()
        let started = Date()
        let task = Task {
            for try await line in runner.streamLines(
                executablePath: "/bin/sh", arguments: ["-c", "echo ready; sleep 30; echo late"], environment: nil
            ) { log.append(line.text) }
        }
        for _ in 0..<100 where log.entries.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(log.entries, ["ready"])
        XCTAssertTrue(activity.isChanging)

        task.cancel()
        _ = try? await task.value
        let hasExited = await activity.waitForCommands(seconds: 10)

        XCTAssertTrue(hasExited)
        XCTAssertLessThan(Date().timeIntervalSince(started), 20)
        XCTAssertEqual(log.entries, ["ready"])
    }

    func testStoppingFromOutsideEndsTheStream() async {
        let activity = HomebrewActivity()
        let runner = SystemProcessRunner(stopSignal: .interrupt, activity: activity)
        let lines = runner.streamLines(executablePath: "/bin/sleep", arguments: ["30"], environment: nil)

        activity.stopAll()

        do {
            for try await _ in lines {}
            XCTFail("a stopped command must not look finished")
        } catch {}
        let hasExited = await activity.waitForCommands(seconds: 10)
        XCTAssertTrue(hasExited)
    }

    func testACommandThatCannotStartIsNotLeftRunning() async {
        let activity = HomebrewActivity()
        let runner = SystemProcessRunner(stopSignal: .interrupt, activity: activity)

        _ = try? await runner.run(executablePath: "/nonexistent/brew", arguments: ["upgrade"], environment: nil)
        do {
            for try await _ in runner.streamLines(executablePath: "/nonexistent/brew", arguments: ["upgrade"], environment: nil) {}
        } catch {}

        XCTAssertFalse(activity.isChanging)
    }
}
