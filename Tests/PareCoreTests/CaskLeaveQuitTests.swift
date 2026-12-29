import XCTest
@testable import PareCore

/// Leave Homebrew asks an open app to quit, and ends it only after a second yes.
final class CaskLeaveQuitTests: XCTestCase {
    private static let tenSeconds: UInt64 = 10_000_000_000
    private static let polite = FakeDesktop.Signal(pid: 10, force: false)
    private static let forced = FakeDesktop.Signal(pid: 10, force: true)

    private struct Outcome {
        let error: Error?
        let isUninstalled: Bool
        let prompts: [[String]]
        let stagedFolders: [String]

        var refusal: CaskLeaveError? { error as? CaskLeaveError }
    }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var prompts: [[String]] = []
        private var uninstalled = false

        func addPrompt(_ names: [String]) { lock.withLock { prompts.append(names) } }
        func markUninstalled() { lock.withLock { uninstalled = true } }
        var result: (prompts: [[String]], isUninstalled: Bool) { lock.withLock { (prompts, uninstalled) } }
    }

    private func leave(
        _ desktop: FakeDesktop, quitRunning: Bool = true, confirm: @escaping @Sendable () -> Bool = { false }
    ) async throws -> Outcome {
        let fm = FileManager.default
        try fm.createDirectory(at: desktop.app, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: desktop.app.deletingLastPathComponent()) }
        let token = "busy-\(UUID().uuidString)"
        let log = Log()
        let leaver = CaskLeaveHomebrew(
            applicationSearchPaths: [], fileManager: fm, uninstall: { _ in log.markUninstalled() }, records: .unchanged, runningApps: desktop,
            quitter: BundleProcessQuitter(
                processes: desktop,
                quitter: ProcessQuitter(inspector: desktop, signaller: desktop, userID: 501, sleep: { desktop.pass($0) }),
                makeContext: { ProcessQuitContext(pareProcessID: 500, paseoSupervisorPID: nil, bundleIdentifier: { _ in nil }) }
            ),
            sleep: { desktop.pass($0) }
        )
        let cask = BrewCask(
            token: token, version: "1", autoUpdates: false, installedAppNames: ["Busy.app"], installDate: nil,
            installedAppPaths: [desktop.app.path], canLeaveHomebrew: true
        )
        var failure: Error?
        do {
            _ = try await Task {
                try await leaver.leave(cask: cask, quitRunning: quitRunning, confirmForceQuit: { names in
                    log.addPrompt(names)
                    return confirm()
                })
            }.value
        } catch {
            failure = error
        }
        let staged = try fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path).filter { $0.contains(token) }
        return Outcome(error: failure, isUninstalled: log.result.isUninstalled, prompts: log.result.prompts, stagedFolders: staged)
    }

    private func assertNothingTouched(_ outcome: Outcome, line: UInt = #line) {
        XCTAssertFalse(outcome.isUninstalled, line: line)
        XCTAssertEqual(outcome.stagedFolders, [], line: line)
    }

    func testAnAppThatQuitsInTimeIsNeverForced() async throws {
        let desktop = FakeDesktop()
        desktop.onTime = { desktop, elapsed in
            if elapsed >= 2_000_000_000 { desktop.end(10) }
        }

        let outcome = try await leave(desktop)

        XCTAssertNil(outcome.error)
        XCTAssertTrue(outcome.isUninstalled)
        XCTAssertEqual(outcome.prompts, [])
        XCTAssertEqual(desktop.signals, [Self.polite])
        XCTAssertEqual(desktop.elapsed, 2_000_000_000, "goes on as soon as the app is gone")
    }

    func testAnAppThatStaysOpenIsKeptWhenTheUserCancels() async throws {
        let desktop = FakeDesktop()

        let outcome = try await leave(desktop, confirm: { false })

        XCTAssertEqual(outcome.refusal, .forceQuitDeclined(["Busy"]))
        XCTAssertEqual(outcome.refusal?.localizedDescription, "Busy is still open. Nothing was changed.")
        XCTAssertEqual(outcome.prompts, [["Busy"]])
        XCTAssertEqual(desktop.signals, [Self.polite])
        XCTAssertEqual(desktop.elapsed, Self.tenSeconds)
        assertNothingTouched(outcome)
    }

    func testAConfirmedForceQuitGoesOn() async throws {
        let desktop = FakeDesktop()
        desktop.onSignal = { desktop, signal in
            if signal.force { desktop.end(signal.pid) }
        }

        let outcome = try await leave(desktop, confirm: { true })

        XCTAssertNil(outcome.error)
        XCTAssertTrue(outcome.isUninstalled)
        XCTAssertEqual(desktop.signals, [Self.polite, Self.forced])
    }

    func testAnAppThatSurvivesTheForceQuitStopsTheLeave() async throws {
        let desktop = FakeDesktop()

        let outcome = try await leave(desktop, confirm: { true })

        XCTAssertEqual(outcome.refusal, .stillOpen(["Busy"]))
        XCTAssertEqual(desktop.signals, [Self.polite, Self.forced])
        assertNothingTouched(outcome)
    }

    func testStopDuringTheWaitNeitherAsksNorForces() async throws {
        let desktop = FakeDesktop()
        desktop.onTime = { _, elapsed in
            if elapsed >= 3_000_000_000 { withUnsafeCurrentTask { $0?.cancel() } }
        }

        let outcome = try await leave(desktop, confirm: { true })

        XCTAssertTrue(outcome.error is CancellationError)
        XCTAssertEqual(outcome.prompts, [])
        XCTAssertEqual(desktop.signals, [Self.polite])
        assertNothingTouched(outcome)
    }

    /// The yes was about the process that was asked, not about one started since.
    func testAnAppOpenedAgainIsNotForced() async throws {
        let samePID = ProcessID(pid: 10, startMicros: 99), newPID = ProcessID(pid: 11, startMicros: 99)
        for relaunched in [samePID, newPID] {
            let desktop = FakeDesktop()

            let outcome = try await leave(desktop, confirm: {
                desktop.end(10)
                desktop.start(relaunched)
                return true
            })

            XCTAssertEqual(outcome.refusal, .stillOpen(["Busy"]), "\(relaunched)")
            XCTAssertEqual(desktop.signals, [Self.polite], "\(relaunched)")
            assertNothingTouched(outcome)
        }
    }

    func testAProcessNoLongerInTheBundleIsNotForced() async throws {
        let desktop = FakeDesktop()

        let outcome = try await leave(desktop, confirm: {
            desktop.start(ProcessID(pid: 10, startMicros: 1), executable: "/Applications/Other.app/Contents/MacOS/Other")
            return true
        })

        XCTAssertEqual(outcome.refusal, .stillOpen(["Busy"]))
        XCTAssertEqual(desktop.signals, [Self.polite])
        assertNothingTouched(outcome)
    }

    func testAnAppPareMayNotQuitIsNamed() async throws {
        let desktop = FakeDesktop(parentPID: 300)

        let outcome = try await leave(desktop, confirm: { true })

        XCTAssertEqual(outcome.refusal, .quitFirst("Busy"))
        XCTAssertEqual(outcome.prompts, [])
        XCTAssertEqual(desktop.signals, [])
        assertNothingTouched(outcome)
    }

    func testWithoutTheOptionAnOpenAppIsRefusedAtOnce() async throws {
        let desktop = FakeDesktop()

        let outcome = try await leave(desktop, quitRunning: false, confirm: { true })

        XCTAssertEqual(outcome.refusal, .appsRunning(["Busy.app"]))
        XCTAssertEqual(outcome.prompts, [])
        XCTAssertEqual(desktop.signals, [])
        assertNothingTouched(outcome)
    }
}

/// For leaves that must not need one.
struct NoAppQuitter: OpenAppQuitting {
    func quit(_ pids: [Int32], ofAppAt path: String) async -> OpenAppQuitResult { .refused }
    func forceQuit(_ ids: [ProcessID], ofAppAt path: String) async -> Bool { false }
}

/// One open app, its process and a clock that only moves when Pare waits.
private final class FakeDesktop: @unchecked Sendable {
    struct Signal: Equatable {
        let pid: Int32
        let force: Bool
    }

    let app: URL
    var onSignal: @Sendable (FakeDesktop, Signal) -> Void = { _, _ in }
    var onTime: @Sendable (FakeDesktop, UInt64) -> Void = { _, _ in }

    private let parentPID: Int32
    private let lock = NSLock()
    private var open: [Int32: (id: ProcessID, executable: String)] = [:]
    private var storedSignals: [Signal] = []
    private var storedElapsed: UInt64 = 0

    init(parentPID: Int32 = 1) {
        self.parentPID = parentPID
        app = FileManager.default.temporaryDirectory.appendingPathComponent("LeaveQuit-\(UUID().uuidString)/Busy.app")
        start(ProcessID(pid: 10, startMicros: 1))
    }

    var signals: [Signal] { lock.withLock { storedSignals } }
    var elapsed: UInt64 { lock.withLock { storedElapsed } }

    func start(_ id: ProcessID, executable: String? = nil) {
        lock.withLock { open[id.pid] = (id, executable ?? app.path + "/Contents/MacOS/Busy") }
    }

    func end(_ pid: Int32) {
        lock.withLock { _ = open.removeValue(forKey: pid) }
    }

    func pass(_ nanos: UInt64) {
        let now = lock.withLock { () -> UInt64 in
            storedElapsed += nanos
            return storedElapsed
        }
        onTime(self, now)
    }

    private var processes: [(id: ProcessID, executable: String)] { lock.withLock { Array(open.values) } }
}

extension FakeDesktop: RunningAppsProviding, ProcessSnapshotProviding, ProcessInspecting, ProcessSignalling {
    func runningApps() -> [RunningApp] {
        processes.map { RunningApp(bundleIdentifier: nil, name: "Busy", bundleURL: app, processID: $0.id.pid) }
    }

    func listProcesses() throws -> [ProcessRecord] {
        processes.map {
            ProcessRecord(
                id: $0.id, parentPID: parentPID, kernelName: "Busy", executablePath: $0.executable,
                footprintBytes: 0, residentBytes: 0, cpuTimeNanos: 0
            )
        }
    }

    func arguments(of pid: Int32) -> [String]? { nil }

    func liveInfo(pid: Int32) -> LiveProcessInfo? {
        processes.first { $0.id.pid == pid }.map {
            LiveProcessInfo(id: $0.id, parentPID: parentPID, uid: 501, ruid: 501, isZombie: false, executablePath: $0.executable)
        }
    }

    func terminate(pid: Int32, force: Bool) -> Int32 {
        let signal = Signal(pid: pid, force: force)
        lock.withLock { storedSignals.append(signal) }
        onSignal(self, signal)
        return 0
    }
}
