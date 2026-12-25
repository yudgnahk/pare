import XCTest
import PareCore
@testable import PareApp

@MainActor
final class ProcessMonitorViewModelTests: XCTestCase {

    private func node(_ pid: Int32, children: [ProcessNode] = []) -> ProcessNode {
        ProcessNode(
            id: ProcessID(pid: pid, startMicros: 1),
            name: "p\(pid)",
            executableName: "p\(pid)",
            footprintBytes: 1,
            residentBytes: 1,
            cpuPercent: nil,
            branchFootprintBytes: 1,
            branchResidentBytes: 1,
            branchCPUPercent: nil,
            descendantCount: children.count,
            paseoAgent: nil,
            children: children
        )
    }

    func testFlattenDescendsOnlyIntoExpandedNodes() {
        let tree = [node(1, children: [node(2, children: [node(3)]), node(4)]), node(5)]

        let collapsed = ProcessRow.flatten(tree, expanded: [])
        XCTAssertEqual(collapsed.map(\.id.pid), [1, 5])

        let expanded = ProcessRow.flatten(tree, expanded: [ProcessID(pid: 1, startMicros: 1)])
        XCTAssertEqual(expanded.map(\.id.pid), [1, 2, 4, 5])
        XCTAssertEqual(expanded.map(\.depth), [0, 1, 1, 0])
        XCTAssertTrue(expanded[0].isExpanded)
        XCTAssertTrue(expanded[1].hasChildren)
        XCTAssertFalse(expanded[1].isExpanded)
    }

    func testToggleExpandsAndCollapses() {
        let model = ProcessMonitorViewModel(monitor: ProcessMonitor(provider: EmptyProvider(), paseo: nil), vitals: nil)
        let id = ProcessID(pid: 7, startMicros: 1)

        model.toggle(id)
        XCTAssertTrue(model.expanded.contains(id))
        model.toggle(id)
        XCTAssertFalse(model.expanded.contains(id))
    }

    func testRefreshPublishesTreeAndStopEndsSampling() async {
        let model = ProcessMonitorViewModel(monitor: ProcessMonitor(provider: EmptyProvider(), paseo: nil), vitals: nil)

        await model.refreshOnce()
        XCTAssertEqual(model.screen.loadState, .loaded)
        XCTAssertEqual(model.tree, .empty)

        model.start()
        XCTAssertTrue(model.isRefreshing)
        model.stop()
        XCTAssertFalse(model.isRefreshing)
    }

    private func samplingModel() -> ProcessMonitorViewModel {
        ProcessMonitorViewModel(monitor: ProcessMonitor(provider: EmptyProvider(), paseo: nil), vitals: nil)
    }

    func testHiddenWindowStopsSampling() {
        let model = samplingModel()
        let host = UUID()
        model.activate(host: host, visible: true)
        XCTAssertTrue(model.isRefreshing)

        model.setWindowVisible(false, host: host)
        XCTAssertFalse(model.isRefreshing)
        model.deactivate(host: host)
    }

    func testHostThatAppearsHiddenDoesNotSample() {
        let model = samplingModel()
        let host = UUID()

        model.activate(host: host, visible: false)
        XCTAssertFalse(model.isRefreshing)

        model.setWindowVisible(true, host: host)
        XCTAssertTrue(model.isRefreshing)
        model.deactivate(host: host)
    }

    func testVisibilityOfAHostThatLeftTheTabIsIgnored() {
        let model = samplingModel()
        let host = UUID()
        model.activate(host: host, visible: false)

        model.deactivate(host: host)
        model.setWindowVisible(true, host: host)
        XCTAssertFalse(model.isRefreshing, "a host off the tab stays stopped")
    }

    func testOneHiddenWindowDoesNotFreezeAnotherVisibleOne() {
        let model = samplingModel()
        let a = UUID(), b = UUID()
        model.activate(host: a, visible: true)
        model.activate(host: b, visible: true)

        model.setWindowVisible(false, host: a)
        XCTAssertTrue(model.isRefreshing)
        model.deactivate(host: a)
        model.deactivate(host: b)
    }

    func testOneWindowLeavingTheTabKeepsAnotherSampling() {
        let model = samplingModel()
        let a = UUID(), b = UUID()
        model.activate(host: a, visible: true)
        model.activate(host: b, visible: true)

        model.deactivate(host: b)
        XCTAssertTrue(model.isRefreshing)
        model.deactivate(host: a)
    }

    func testAllWindowsHiddenStopsSampling() {
        let model = samplingModel()
        let a = UUID(), b = UUID()
        model.activate(host: a, visible: true)
        model.activate(host: b, visible: true)

        model.setWindowVisible(false, host: a)
        model.setWindowVisible(false, host: b)
        XCTAssertFalse(model.isRefreshing)
        XCTAssertFalse(model.hasVisibleHost)
    }

    func testLastWindowLeavingStopsSampling() {
        let model = samplingModel()
        let a = UUID(), b = UUID()
        model.activate(host: a, visible: true)
        model.activate(host: b, visible: false)

        model.deactivate(host: a)
        XCTAssertFalse(model.isRefreshing)
        model.deactivate(host: b)
        XCTAssertFalse(model.isRefreshing)
    }

    func testHiddenWindowResumesAfterTheOtherLeft() {
        let model = samplingModel()
        let a = UUID(), b = UUID()
        model.activate(host: a, visible: true)
        model.activate(host: b, visible: false)
        model.deactivate(host: a)
        XCTAssertFalse(model.isRefreshing)

        model.setWindowVisible(true, host: b)
        XCTAssertTrue(model.isRefreshing)
        model.deactivate(host: b)
    }

    func testSnapshotFixtureIsAPopulatedTreeUnderTheFakeRoot() {
        let tree = SnapshotFixtures.processTree

        XCTAssertGreaterThan(tree.processCount, 10)
        let agents = tree.roots.flatMap(\.children).compactMap(\.paseoAgent)
        XCTAssertFalse(agents.isEmpty)
        for agent in agents {
            XCTAssertTrue(agent.cwd?.hasPrefix(SnapshotFixtures.root + "/") == true, agent.cwd ?? "nil")
        }
        XCTAssertLessThan(tree.totalResidentBytes, tree.totalFootprintBytes)
    }

    func testSnapshotFixtureHasRowsThatMayAndMayNotBeQuit() {
        let eligibility = ProcessQuitPolicy.eligibility(in: SnapshotFixtures.processTree, context: SnapshotFixtures.processQuitContext)

        XCTAssertEqual(eligibility[SnapshotFixtures.xcodeProcess], .allowed)
        XCTAssertEqual(eligibility[SnapshotFixtures.slackProcess], .allowed)
        XCTAssertEqual(eligibility[SnapshotFixtures.paseoProcess], .viaPaseo(agentID: nil))
        XCTAssertEqual(eligibility[ProcessID(pid: 3300, startMicros: 1)], .blocked(.systemProcess), "Finder")
    }

    func testPinnedTreePublishesRepeatedKinds() {
        let model = ProcessMonitorViewModel.fixture()

        model.applySnapshotTree(SnapshotFixtures.processTree, expanded: [])

        XCTAssertEqual(Set(model.screen.kinds.map(\.name)), ["Claude Code", "gitnexus mcp", "code-review-graph serve"])
        XCTAssertEqual(model.screen.kinds.first?.name, "Claude Code")
        XCTAssertTrue(model.screen.kinds.allSatisfy { $0.processCount == 3 })
    }

    func testOpenInPaseoTargetsThePaseoAppWithTheAgentLink() throws {
        let app = URL(fileURLWithPath: "/Applications/Paseo.app")
        var opened: [(URL?, URL)] = []
        let launcher = PaseoLauncher(appURL: { app }, serverID: { "srv_abc" }, openInApp: { opened.append(($0, $1)) })
        let model = ProcessMonitorViewModel(monitor: ProcessMonitor(provider: EmptyProvider(), paseo: nil), vitals: nil, paseo: launcher)
        let agent = PaseoAgentInfo(id: try XCTUnwrap(UUID(uuidString: "0B221517-AAFA-461F-BFF5-0B201ECEF295")), cwd: nil, lastStatus: "idle", lastActivityAt: nil)

        model.openInPaseo(agent)

        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(opened.first?.0?.absoluteString, "paseo://h/srv_abc/agent/0b221517-aafa-461f-bff5-0b201ecef295")
        XCTAssertEqual(opened.first?.1, app)
    }

    func testUnreadableServerIDStillActivatesPaseo() {
        let app = URL(fileURLWithPath: "/Applications/Paseo.app")
        var opened: [(URL?, URL)] = []
        let launcher = PaseoLauncher(appURL: { app }, serverID: { nil }, openInApp: { opened.append(($0, $1)) })

        launcher.open(agentID: UUID())

        XCTAssertEqual(opened.count, 1)
        XCTAssertNil(opened.first?.0)
    }

    func testMissingPaseoHidesTheButtonAndOpensNothing() {
        var opened = 0
        let launcher = PaseoLauncher(appURL: { nil }, serverID: { "srv_abc" }, openInApp: { _, _ in opened += 1 })
        let model = ProcessMonitorViewModel(monitor: ProcessMonitor(provider: EmptyProvider(), paseo: nil), vitals: nil, paseo: launcher)

        model.start()
        model.stop()
        launcher.open(agentID: UUID())

        XCTAssertFalse(model.canOpenPaseo)
        XCTAssertEqual(opened, 0)
    }

    func testDurationAndQuietFormatting() {
        XCTAssertEqual(ProcessFormat.duration(-5), "<1 min")
        XCTAssertEqual(ProcessFormat.duration(59), "<1 min")
        XCTAssertEqual(ProcessFormat.duration(52 * 60), "52 min")
        XCTAssertEqual(ProcessFormat.duration(3 * 3600 + 59 * 60), "3 h")
        XCTAssertEqual(ProcessFormat.duration(2 * 86400), "2 d")
        XCTAssertNil(ProcessFormat.quiet(nil))
        XCTAssertNil(ProcessFormat.quiet(119))
        XCTAssertEqual(ProcessFormat.quiet(7 * 60), "quiet 7 min")
    }

    func testMemoryAndCPUFormatting() {
        XCTAssertEqual(ProcessFormat.memory(0), "0 KB")
        XCTAssertEqual(ProcessFormat.memory(16 << 30), "16 GB", "a 16 GB Mac, not 17.18 GB")
        XCTAssertEqual(ProcessFormat.cpu(nil), "—")
        XCTAssertEqual(ProcessFormat.cpu(0.05), "0%")
        XCTAssertEqual(ProcessFormat.cpu(3.24), "3.2%")
        XCTAssertEqual(ProcessFormat.cpu(45.6), "46%")
    }

    func testAccessibilityValueReadsTheBranchNumbers() {
        let measured = ProcessNode(
            id: ProcessID(pid: 9, startMicros: 1), name: "p9", executableName: "p9",
            footprintBytes: 1, residentBytes: 1, cpuPercent: 3.24,
            branchFootprintBytes: 2_000_000, branchResidentBytes: 1_000_000, branchCPUPercent: 3.24,
            descendantCount: 0, paseoAgent: nil, children: []
        )

        XCTAssertEqual(
            ProcessFormat.accessibilityValue(.init(branchOf: measured)),
            "Memory \(ProcessFormat.memory(2_000_000)), \(ProcessFormat.memory(1_000_000)) in RAM now, CPU 3.2%"
        )
        XCTAssertTrue(ProcessFormat.accessibilityValue(.init(branchOf: node(1))).hasSuffix("CPU not measured yet"))
    }

    func testAChipsNameInTheSearchShowsEveryCopy() {
        let model = ProcessMonitorViewModel.fixture()
        model.applySnapshotTree(SnapshotFixtures.processTree, expanded: [])

        model.query = "gitnexus mcp"

        let visible = model.screen.rows.map(\.name)
        XCTAssertEqual(visible.filter { $0 == "gitnexus mcp" }.count, 3)
        XCTAssertEqual(model.screen.rows.first?.id, SnapshotFixtures.paseoProcess, "under the branch that holds them")
        XCTAssertTrue(model.expanded.isEmpty, "the tree behind the search is as it was")
    }

    func testSnapshotPinsVitals() {
        let model = ProcessMonitorViewModel.fixture()
        model.applySnapshotTree(SnapshotFixtures.processTree, expanded: [])
        XCTAssertEqual(model.screen.vitals, SnapshotFixtures.vitals)
    }

    private func quitModel(
        alive: Bool, signals: QuitRecorder, provider: ProcessSnapshotProviding = EmptyProvider()
    ) -> ProcessMonitorViewModel {
        let context = ProcessQuitContext(pareProcessID: 999, paseoSupervisorPID: nil, bundleIdentifier: { _ in nil })
        let inspector = QuitInspector(alive: alive, signals: signals)
        let quitter = ProcessQuitter(inspector: inspector, signaller: signals, userID: QuitInspector.user, sleep: { _ in })
        let model = ProcessMonitorViewModel(
            monitor: ProcessMonitor(provider: provider, paseo: nil),
            vitals: nil,
            paseo: PaseoLauncher(appURL: { nil }, serverID: { nil }, openInApp: { _, _ in }),
            quitter: quitter,
            makeQuitContext: { context }
        )
        let slack = ProcessNode(
            id: QuitInspector.slack, name: "Slack", executableName: "Slack", executablePath: "/Applications/Slack.app/Contents/MacOS/Slack",
            footprintBytes: 300 << 20, residentBytes: 1, cpuPercent: nil, branchFootprintBytes: 300 << 20, branchResidentBytes: 1,
            branchCPUPercent: nil, descendantCount: 0, paseoAgent: nil, children: []
        )
        let system = ProcessNode(
            id: ProcessID(pid: 77, startMicros: 1), name: "trustd", executableName: "trustd", executablePath: "/usr/libexec/trustd",
            footprintBytes: 1, residentBytes: 1, cpuPercent: nil, branchFootprintBytes: 1, branchResidentBytes: 1,
            branchCPUPercent: nil, descendantCount: 0, paseoAgent: nil, children: []
        )
        model.applySnapshotTree(ProcessTree(roots: [slack, system]), expanded: [])
        return model
    }

    private let slackTarget = ProcessQuitRequest.Target(id: QuitInspector.slack, name: "Slack")

    private func request(_ target: ProcessQuitRequest.Target) -> ProcessQuitRequest {
        ProcessQuitRequest(targets: [target], memoryBytes: 1, residentBytes: 1)
    }

    private func waitForQuit(_ model: ProcessMonitorViewModel) async {
        var tries = 0
        while model.isQuitting, tries < 400 {
            try? await Task.sleep(nanoseconds: 5_000_000)
            tries += 1
        }
    }

    func testOnlyAllowedProcessesCanBeSelected() {
        let model = quitModel(alive: false, signals: QuitRecorder())

        model.toggleSelection(ProcessID(pid: 77, startMicros: 1))
        model.toggleSelection(QuitInspector.slack)

        XCTAssertEqual(model.selection, [QuitInspector.slack])
        XCTAssertEqual(model.eligibility[ProcessID(pid: 77, startMicros: 1)], .blocked(.systemProcess))
    }

    func testSelectionIsPrunedWhenTheProcessLeaves() {
        let model = quitModel(alive: false, signals: QuitRecorder())
        model.toggleSelection(QuitInspector.slack)

        model.applySnapshotTree(.empty, expanded: [])

        XCTAssertTrue(model.selection.isEmpty)
    }

    func testQuitNeedsConfirmationThenSignalsOnce() async {
        let signals = QuitRecorder()
        let model = quitModel(alive: false, signals: signals)
        model.toggleSelection(QuitInspector.slack)

        model.requestQuit()
        XCTAssertEqual(model.quitRequest?.targets.map(\.name), ["Slack"])
        XCTAssertEqual(model.quitRequest?.memoryBytes, 300 << 20)
        XCTAssertTrue(signals.calls.isEmpty, "nothing happens before the question is answered")

        model.confirmQuit()
        await waitForQuit(model)

        XCTAssertEqual(signals.calls, [false])
        XCTAssertNil(model.forceQuitRequest)
        XCTAssertEqual(model.quitResult?.quitNames, ["Slack"])
        XCTAssertEqual(model.quitResult?.problems, [])
        XCTAssertNil(model.quitResult?.freedBytes, "no meter was read, so nothing is claimed")
    }

    func testNoProcessIsSignalledWhileATaskIsInProgress() async {
        let signals = QuitRecorder()
        let model = quitModel(alive: true, signals: signals)
        let waiting = "Waiting for “Uninstalling Tidepool”."
        model.toggleSelection(QuitInspector.slack)
        model.requestQuit()
        XCTAssertNotNil(model.quitRequest)
        // The task starts while the question is open.
        model.busyCheck = { "Uninstalling Tidepool" }

        model.confirmQuit()
        await waitForQuit(model)
        XCTAssertNil(model.quitRequest)
        XCTAssertEqual(model.quitResult?.problems, [waiting])
        XCTAssertEqual(model.selection, [QuitInspector.slack], "the tick is still there to try again")

        model.quitResult = ProcessQuitResult().adding([.init(target: slackTarget, problem: .stillRunning)])
        model.forceQuitRequest = request(slackTarget)
        model.confirmForceQuit()
        await waitForQuit(model)
        XCTAssertNil(model.forceQuitRequest)
        XCTAssertEqual(model.quitResult?.problems, [waiting, "Slack is still running."])

        model.requestQuit()
        XCTAssertNil(model.quitRequest, "No question while nothing may be quit")
        XCTAssertEqual(model.quitResult?.problems, [waiting])
        XCTAssertTrue(signals.calls.isEmpty)
    }

    func testSurvivorsOfferForceQuit() async {
        let signals = QuitRecorder()
        let provider = SlackProvider(inspector: QuitInspector(alive: true, signals: signals))
        let model = quitModel(alive: true, signals: signals, provider: provider)
        model.activate(host: UUID(), visible: true)

        model.requestQuit(only: QuitInspector.slack)
        model.confirmQuit()
        await waitForQuit(model)

        XCTAssertEqual(model.forceQuitRequest?.targets.map(\.id), [QuitInspector.slack])
        XCTAssertEqual(model.quitResult?.problems, ["Slack is still running."])
        XCTAssertEqual(signals.calls, [false], "force is only offered")

        model.confirmQuit()
        XCTAssertFalse(model.isQuitting, "the first answer cannot stand for the second")

        model.confirmForceQuit()
        await waitForQuit(model)
        XCTAssertEqual(signals.calls, [false, true])
        XCTAssertNil(model.forceQuitRequest)
        XCTAssertEqual(model.quitResult?.problems, ["Slack is still running."], "named once")
    }

    func testCancellingForceQuitSendsNothingAndKeepsTheResult() async {
        let signals = QuitRecorder()
        let provider = SlackProvider(inspector: QuitInspector(alive: true, signals: signals))
        let model = quitModel(alive: true, signals: signals, provider: provider)
        model.activate(host: UUID(), visible: true)
        model.requestQuit(only: QuitInspector.slack)
        model.confirmQuit()
        await waitForQuit(model)

        XCTAssertTrue(model.cancelQuestion())
        model.confirmForceQuit()

        XCTAssertFalse(model.isQuitting)
        XCTAssertEqual(signals.calls, [false])
        XCTAssertEqual(model.quitResult?.problems, ["Slack is still running."])
        XCTAssertTrue(model.showsQuitBar)
    }

    func testNoForceQuitQuestionWaitsOnATabThatWasLeft() async {
        let signals = QuitRecorder()
        let provider = SlackProvider(inspector: QuitInspector(alive: true, signals: signals))
        let model = quitModel(alive: true, signals: signals, provider: provider)
        let host = UUID()
        model.activate(host: host, visible: true)
        model.requestQuit(only: QuitInspector.slack)
        model.confirmQuit()

        model.deactivate(host: host)
        XCTAssertTrue(model.isQuitting, "an answer already given is carried out")
        await waitForQuit(model)

        XCTAssertNil(model.forceQuitRequest)
        XCTAssertEqual(model.quitResult?.problems, ["Slack is still running."], "said when the user comes back")
    }

    func testQuitBarShowsForSelectionQuittingOrResult() {
        let model = quitModel(alive: false, signals: QuitRecorder())
        XCTAssertFalse(model.showsQuitBar)

        model.toggleSelection(QuitInspector.slack)
        XCTAssertTrue(model.showsQuitBar)

        model.clearSelection()
        XCTAssertFalse(model.showsQuitBar)
        model.requestQuit(only: QuitInspector.slack)
        XCTAssertTrue(model.showsQuitBar, "a question about a row that is not ticked")

        model.quitRequest = nil
        model.forceQuitRequest = request(slackTarget)
        XCTAssertTrue(model.showsQuitBar)

        model.forceQuitRequest = nil
        model.quitResult = ProcessQuitResult().adding([.init(target: slackTarget, problem: nil)])
        XCTAssertTrue(model.showsQuitBar, "the result stays on screen after the selection empties")

        model.quitResult = nil
        model.update { $0.quitting = ProcessQuitProgress(targets: [self.slackTarget], isForced: false) }
        XCTAssertTrue(model.showsQuitBar)
    }

    func testQuitRequestsAreIgnoredWhileQuitting() {
        let model = quitModel(alive: false, signals: QuitRecorder())
        model.toggleSelection(QuitInspector.slack)
        model.update { $0.quitting = ProcessQuitProgress(targets: [self.slackTarget], isForced: false) }

        model.requestQuit()
        model.requestQuit(only: QuitInspector.slack)

        XCTAssertNil(model.quitRequest)
    }

    func testExpandedRowsArePrunedWhenTheProcessLeaves() async {
        let model = quitModel(alive: false, signals: QuitRecorder())
        model.toggle(QuitInspector.slack)

        await model.refreshOnce()

        XCTAssertTrue(model.expanded.isEmpty)
    }

    func testRowMenuQuitIgnoresBlockedProcesses() {
        let model = quitModel(alive: false, signals: QuitRecorder())

        model.requestQuit(only: ProcessID(pid: 77, startMicros: 1))

        XCTAssertNil(model.quitRequest)
    }
}

private struct EmptyProvider: ProcessSnapshotProviding {
    func listProcesses() throws -> [ProcessRecord] { [] }
    func arguments(of pid: Int32) -> [String]? { nil }
}

/// Kernel stand-in for one Slack process that either exits on SIGTERM or keeps running.
private struct QuitInspector: ProcessInspecting {
    static let user: uid_t = 501
    static let slack = ProcessID(pid: 4242, startMicros: 9)
    let alive: Bool
    let signals: QuitRecorder

    func liveInfo(pid: Int32) -> LiveProcessInfo? {
        guard pid == Self.slack.pid, alive || signals.calls.isEmpty else { return nil }
        return LiveProcessInfo(id: Self.slack, parentPID: 1, uid: Self.user, ruid: Self.user, isZombie: false,
                               executablePath: "/Applications/Slack.app/Contents/MacOS/Slack")
    }
}

/// Lists Slack for as long as the kernel stand-in says it runs.
private struct SlackProvider: ProcessSnapshotProviding {
    let inspector: QuitInspector

    func listProcesses() throws -> [ProcessRecord] {
        guard let live = inspector.liveInfo(pid: QuitInspector.slack.pid) else { return [] }
        return [ProcessRecord(
            id: live.id, parentPID: live.parentPID, kernelName: "Slack", executablePath: live.executablePath,
            footprintBytes: 300 << 20, residentBytes: 1, cpuTimeNanos: 0
        )]
    }

    func arguments(of pid: Int32) -> [String]? { nil }
}

/// Records whether each signal was forced.
private final class QuitRecorder: ProcessSignalling, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Bool] = []

    var calls: [Bool] {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    func terminate(pid: Int32, force: Bool) -> Int32 {
        lock.lock(); defer { lock.unlock() }
        stored.append(force)
        return 0
    }
}
