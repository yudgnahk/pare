import XCTest
@testable import PareCore

final class ProcessQuitterTests: XCTestCase {

    private let user: uid_t = 501
    private let pare: Int32 = 500
    private let target = ProcessID(pid: 42, startMicros: 7)

    private func live(_ id: ProcessID, parent: Int32 = 1, uid: uid_t? = nil, zombie: Bool = false,
                      path: String? = "/Applications/Slack.app/Contents/MacOS/Slack") -> LiveProcessInfo {
        LiveProcessInfo(id: id, parentPID: parent, uid: uid ?? user, ruid: uid ?? user, isZombie: zombie, executablePath: path)
    }

    private func context(supervisor: Int32? = nil) -> ProcessQuitContext {
        ProcessQuitContext(pareProcessID: pare, paseoSupervisorPID: supervisor, bundleIdentifier: { path in
            path == "/Applications/Paseo.app" ? PaseoDeepLink.appBundleIdentifier : nil
        })
    }

    private func makeQuitter(_ inspector: FakeInspector, _ signaller: FakeSignaller) -> ProcessQuitter {
        ProcessQuitter(inspector: inspector, signaller: signaller, userID: user, sleep: { _ in })
    }

    private func standardInspector() -> FakeInspector {
        FakeInspector([pare: live(ProcessID(pid: pare, startMicros: 1), path: "/Applications/Pare.app/Contents/MacOS/PareApp"),
                       42: live(target)])
    }

    func testSignalsAMatchingProcessOnceWithSIGTERM() async {
        let signaller = FakeSignaller()
        let outcomes = await makeQuitter(standardInspector(), signaller).quit([target], context: context())

        XCTAssertEqual(outcomes[target], .signalled)
        XCTAssertEqual(signaller.calls, [.init(pid: 42, force: false)])
    }

    func testReusedPidIsNotSignalled() async {
        let inspector = standardInspector()
        inspector.processes[42] = live(ProcessID(pid: 42, startMicros: 8))
        let signaller = FakeSignaller()

        let outcomes = await makeQuitter(inspector, signaller).quit([target], context: context())

        XCTAssertEqual(outcomes[target], .changed)
        XCTAssertTrue(signaller.calls.isEmpty)
    }

    func testGoneZombieOrForeignProcessesAreNotSignalled() async {
        let signaller = FakeSignaller()
        let inspector = standardInspector()
        let quitter = makeQuitter(inspector, signaller)

        inspector.processes[42] = nil
        let gone = await quitter.quit([target], context: context())
        inspector.processes[42] = live(target, zombie: true)
        let zombie = await quitter.quit([target], context: context())
        inspector.processes[42] = live(target, uid: 0)
        let root = await quitter.quit([target], context: context())
        inspector.processes[42] = live(target, path: "/usr/libexec/trustd")
        let system = await quitter.quit([target], context: context())

        XCTAssertEqual(gone[target], .gone)
        XCTAssertEqual(zombie[target], .gone)
        XCTAssertEqual(root[target], .blocked(.notYours))
        XCTAssertEqual(system[target], .blocked(.systemProcess))
        XCTAssertTrue(signaller.calls.isEmpty)
    }

    func testNeverSignalsPidOneOrBelow() async {
        let signaller = FakeSignaller()
        let ids = [ProcessID(pid: 1, startMicros: 1), ProcessID(pid: 0, startMicros: 1), ProcessID(pid: -1, startMicros: 1)]
        let outcomes = await makeQuitter(standardInspector(), signaller).quit(ids, context: context())

        XCTAssertTrue(outcomes.values.allSatisfy { $0 == .blocked(.systemProcess) })
        XCTAssertTrue(signaller.calls.isEmpty)
    }

    func testLiveAncestryProtectsPareAndPaseo() async {
        let signaller = FakeSignaller()
        let inspector = standardInspector()
        let quitter = makeQuitter(inspector, signaller)

        inspector.processes[pare] = live(ProcessID(pid: pare, startMicros: 1), parent: 42)
        let parentOfPare = await quitter.quit([target], context: context())
        inspector.processes[pare] = live(ProcessID(pid: pare, startMicros: 1))
        inspector.processes[42] = live(target, parent: pare)
        let childOfPare = await quitter.quit([target], context: context())
        inspector.processes[60] = live(ProcessID(pid: 60, startMicros: 1), path: "/Applications/Paseo.app/Contents/MacOS/Paseo")
        inspector.processes[42] = live(target, parent: 60)
        let underPaseo = await quitter.quit([target], context: context())
        inspector.processes[42] = live(target, parent: 61)
        inspector.processes[61] = live(ProcessID(pid: 61, startMicros: 1), path: "/usr/local/bin/node")
        let underSupervisor = await quitter.quit([target], context: context(supervisor: 61))

        XCTAssertEqual(parentOfPare[target], .blocked(.runsPare))
        XCTAssertEqual(childOfPare[target], .blocked(.startedByPare))
        XCTAssertEqual(underPaseo[target], .blocked(.paseo))
        XCTAssertEqual(underSupervisor[target], .blocked(.paseo))
        XCTAssertTrue(signaller.calls.isEmpty)
    }

    func testForceQuitNeedsAnEarlierQuitOfTheSameProcess() async {
        let signaller = FakeSignaller()
        let quitter = makeQuitter(standardInspector(), signaller)

        let early = await quitter.forceQuit([target], context: context())
        XCTAssertEqual(early[target], .notAskedFirst)
        XCTAssertTrue(signaller.calls.isEmpty)

        _ = await quitter.quit([target], context: context())
        let forced = await quitter.forceQuit([target], context: context())
        XCTAssertEqual(forced[target], .signalled)
        XCTAssertEqual(signaller.calls, [.init(pid: 42, force: false), .init(pid: 42, force: true)])

        let again = await quitter.forceQuit([target], context: context())
        XCTAssertEqual(again[target], .notAskedFirst, "the token is used up")
    }

    func testSignalErrorsAreReported() async {
        let signaller = FakeSignaller()
        signaller.result = EPERM
        let failed = await makeQuitter(standardInspector(), signaller).quit([target], context: context())
        signaller.result = ESRCH
        let gone = await makeQuitter(standardInspector(), signaller).quit([target], context: context())

        XCTAssertEqual(failed[target], .failed(errno: EPERM))
        XCTAssertEqual(gone[target], .gone)
    }

    func testSurvivorsAreThoseStillAliveAfterTheWait() async {
        let inspector = standardInspector()
        let other = ProcessID(pid: 43, startMicros: 1)
        inspector.processes[43] = live(other)
        let quitter = makeQuitter(inspector, FakeSignaller())

        inspector.processes[43] = nil
        let survivors = await quitter.survivors(of: [target, other], timeoutNanos: 500_000_000)

        XCTAssertEqual(survivors, [target])
    }
}

final class FakeInspector: ProcessInspecting, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Int32: LiveProcessInfo]

    init(_ processes: [Int32: LiveProcessInfo]) {
        stored = processes
    }

    var processes: [Int32: LiveProcessInfo] {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }

    func liveInfo(pid: Int32) -> LiveProcessInfo? {
        processes[pid]
    }
}

final class FakeSignaller: ProcessSignalling, @unchecked Sendable {
    struct Call: Equatable {
        let pid: Int32
        let force: Bool
    }

    private let lock = NSLock()
    private var storedCalls: [Call] = []
    private var storedResult: Int32 = 0

    var calls: [Call] {
        lock.lock(); defer { lock.unlock() }
        return storedCalls
    }

    var result: Int32 {
        get { lock.lock(); defer { lock.unlock() }; return storedResult }
        set { lock.lock(); storedResult = newValue; lock.unlock() }
    }

    func terminate(pid: Int32, force: Bool) -> Int32 {
        lock.lock(); defer { lock.unlock() }
        storedCalls.append(Call(pid: pid, force: force))
        return storedResult
    }
}
