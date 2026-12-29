import XCTest
@testable import PareApp
@testable import PareCore

/// Quit checks read the whole tree: every answer is the same with macOS's processes hidden and shown.
@MainActor
final class ProcessMacOSQuitTests: XCTestCase {
    private let slack = ScreenProcess(pid: 10, name: "Slack", mb: 900)
    private let slackd = ScreenProcess(pid: 11, parent: 10, name: "slackd", mb: 20, binary: "/usr/libexec/slackd")
    /// The user's own, two levels under Slack with macOS between.
    private let plugin = ScreenProcess(pid: 12, parent: 11, name: "Plugin", mb: 30)
    private let trustd = ScreenProcess(pid: 40, name: "trustd", mb: 700, binary: "/usr/libexec/trustd")
    private let importer = ScreenProcess(pid: 41, parent: 40, name: "Importer", mb: 600)
    /// Pare itself in the fixture's quit context, started through a macOS process.
    private let launcher = ScreenProcess(pid: 70, name: "Launcher")
    private let opener = ScreenProcess(pid: 71, parent: 70, name: "opener", binary: "/usr/libexec/opener")
    private let pare = ScreenProcess(pid: 999, parent: 71, name: "Pare")
    private let shell = ScreenProcess(pid: 80, name: "Shell")
    private let runner = ScreenProcess(pid: 81, parent: 80, name: "runner", binary: "/usr/sbin/runner")
    private let agent = ScreenProcess(
        pid: 82, parent: 81, name: "Claude Code",
        agent: PaseoAgentInfo(id: UUID(uuidString: "00000000-0000-0000-0000-000000000082")!, cwd: nil, lastStatus: "running", lastActivityAt: nil)
    )

    private var everything: [ScreenProcess] {
        [slack, slackd, plugin, trustd, importer, launcher, opener, pare, shell, runner, agent]
    }

    /// Everything about quitting that the user or a signal depends on.
    private struct Decided: Equatable {
        struct Question: Equatable {
            let targets: [ProcessQuitRequest.Target]
            let memoryBytes: UInt64
            let residentBytes: UInt64
            let hasChildren: Bool

            init(_ request: ProcessQuitRequest) {
                targets = request.targets
                memoryBytes = request.memoryBytes
                residentBytes = request.residentBytes
                hasChildren = request.hasChildren
            }
        }

        let eligibility: [ProcessID: ProcessQuitEligibility]
        let ticks: Set<ProcessID>
        let tickedBytes: UInt64
        let question: Question?
        let forceQuestion: Question?
        let result: ProcessQuitResult?
        let suggestions: [QuitSuggestion]
        let health: SystemHealth

        @MainActor
        init(_ model: ProcessMonitorViewModel) {
            eligibility = model.eligibility
            ticks = model.selection
            tickedBytes = model.screen.selectedBytes
            question = model.quitRequest.map(Question.init)
            forceQuestion = model.forceQuitRequest.map(Question.init)
            result = model.quitResult
            suggestions = model.screen.suggestions
            health = model.screen.health
        }
    }

    private func sample(_ model: ProcessMonitorViewModel, _ processes: [ScreenProcess]) {
        let reading = SystemVitalsReading(memoryTotalBytes: 16 << 30, memoryPressure: .warning, swapUsedBytes: 0)
        model.applySnapshotTree(ScreenProcess.tree(processes), expanded: [], readings: [reading])
    }

    /// The same clicks and samples, noted after each.
    private func story(showingMacOS: Bool) -> [Decided] {
        let model = ProcessMonitorViewModel.fixture()
        if showingMacOS { model.toggleMacOS() }
        var steps: [Decided] = []
        func note() { steps.append(Decided(model)) }

        sample(model, everything); note()
        for process in everything { model.toggleSelection(process.id) }; note()
        model.requestQuit(); note()
        sample(model, everything.filter { $0.pid != plugin.pid }); note()
        model.cancelQuestion(); note()
        model.requestQuit(only: slack.id); note()
        sample(model, [trustd, importer]); note()
        model.dismissQuitResult()
        model.update { $0.forceQuitRequest = $0.makeRequest(targets: [.init(id: self.importer.id, name: self.importer.name)]) }; note()
        sample(model, [trustd]); note()
        XCTAssertEqual(model.screen.macOSLine?.isShown, showingMacOS)
        return steps
    }

    func testTheSameClicksDecideTheSameHiddenOrShown() {
        let hidden = story(showingMacOS: false)

        XCTAssertEqual(hidden, story(showingMacOS: true))
        XCTAssertEqual(hidden[1].ticks, [slack.id, plugin.id, importer.id], "only what may be quit, wherever it is listed")
        XCTAssertEqual(hidden[1].tickedBytes, 1_550 << 20, "Plugin is counted inside Slack's branch")
        XCTAssertEqual(hidden[2].question?.targets.map(\.name), ["Importer", "Slack", "Plugin"])
        XCTAssertEqual(hidden[3].question?.targets.map(\.name), ["Importer", "Slack"])
        XCTAssertEqual(hidden[5].question?.hasChildren, true, "macOS's helper under Slack counts")
        XCTAssertNil(hidden[6].question, "Slack ended")
        XCTAssertEqual(hidden[7].forceQuestion?.targets.map(\.name), ["Importer"])
        XCTAssertEqual(hidden[8].result?.quitNames, ["Importer"])
    }

    func testBlocksReachThroughAHiddenProcess() {
        let model = ProcessMonitorViewModel.fixture()
        sample(model, everything)
        let expected: [ProcessID: ProcessQuitEligibility] = [
            launcher.id: .blocked(.runsPare), shell.id: .blocked(.runsPaseoAgents), pare.id: .blocked(.pare)
        ]
        for (id, eligibility) in expected { XCTAssertEqual(model.eligibility[id], eligibility) }

        let rows = model.screen.rows
        XCTAssertEqual(rows.first { $0.id == launcher.id }?.lockReason, "Pare runs under it.")
        XCTAssertEqual(rows.first { $0.id == shell.id }?.lockReason, "Paseo agents run under it.")
        for process in [launcher, shell] {
            model.toggleSelection(process.id)
            model.requestQuit(only: process.id)
        }
        XCTAssertTrue(model.selection.isEmpty)
        XCTAssertNil(model.quitRequest)
    }

    func testNoProcessOfTheUserIsHidden() {
        let model = ProcessMonitorViewModel.fixture()
        sample(model, everything)
        for process in everything { model.toggle(process.id) }

        let macOS: Set<Int32> = [slackd.pid, trustd.pid, opener.pid, runner.pid]
        let listed = model.screen.rows.map(\.id.pid)
        XCTAssertEqual(Set(listed), Set(everything.map(\.pid)).subtracting(macOS))
        XCTAssertEqual(listed.count, Set(listed).count)
        XCTAssertEqual(model.screen.countText, "\(listed.count) processes", "the toolbar agrees with the rows")
        XCTAssertEqual(model.screen.macOSLine?.summary.contains(" 4 processes "), true)
    }

    func testShowingOrHidingKeepsTicksAndWhileAskingOnlyCancels() {
        let model = ProcessMonitorViewModel.fixture()
        sample(model, everything)
        model.toggleSelection(importer.id)
        let before = Decided(model)

        model.toggleMacOS()
        XCTAssertEqual(Decided(model), before)

        model.requestQuit()
        model.toggleMacOS()
        XCTAssertFalse(model.isAsking)
        XCTAssertEqual(model.screen.macOSLine?.isShown, true, "the click that cancels does nothing else")
        XCTAssertEqual(model.selection, [importer.id])
    }

    // MARK: - Survivors

    func testASurvivorIsOfferedForceQuitHiddenOrShown() async {
        for showsMacOS in [false, true] {
            let signals = SignalLog()
            let model = quitModel(signals)
            model.activate(host: UUID(), visible: false)
            await model.refreshOnce()
            if showsMacOS { model.toggleMacOS() }

            model.requestQuit(only: importer.id)
            model.confirmQuit()
            await waitForQuit(model)

            XCTAssertEqual(model.forceQuitRequest?.targets.map(\.id), [importer.id])
            XCTAssertEqual(model.quitResult?.problems, ["Importer is still running."])
            XCTAssertEqual(signals.calls, [SignalLog.Call(pid: importer.pid, isForced: false)], "force is only offered")

            model.confirmForceQuit()
            await waitForQuit(model)
            XCTAssertEqual(signals.calls.last, SignalLog.Call(pid: importer.pid, isForced: true))
            XCTAssertEqual(signals.calls.count, 2, "never the macOS process above it")
        }
    }

    private func quitModel(_ signals: SignalLog) -> ProcessMonitorViewModel {
        let processes = [trustd, importer]
        return ProcessMonitorViewModel(
            monitor: ProcessMonitor(provider: ScreenProvider(processes), paseo: nil),
            vitals: nil,
            paseo: PaseoLauncher(appURL: { nil }, serverID: { nil }, openInApp: { _, _ in }),
            quitter: ProcessQuitter(inspector: Kernel(processes: processes), signaller: signals, userID: Kernel.user, sleep: { _ in }),
            makeQuitContext: { ProcessQuitContext(pareProcessID: 999, paseoSupervisorPID: nil, bundleIdentifier: { _ in nil }) }
        )
    }

    private func waitForQuit(_ model: ProcessMonitorViewModel) async {
        var tries = 0
        while model.isQuitting, tries < 400 {
            try? await Task.sleep(nanoseconds: 5_000_000)
            tries += 1
        }
    }
}

/// A kernel whose processes ignore every signal.
private struct Kernel: ProcessInspecting {
    static let user: uid_t = 501
    let processes: [ScreenProcess]

    func liveInfo(pid: Int32) -> LiveProcessInfo? {
        processes.first { $0.pid == pid }.map {
            LiveProcessInfo(id: $0.id, parentPID: $0.parent, uid: Self.user, ruid: Self.user, isZombie: false, executablePath: $0.path)
        }
    }
}

private final class SignalLog: ProcessSignalling, @unchecked Sendable {
    struct Call: Equatable {
        let pid: Int32
        let isForced: Bool
    }

    private let lock = NSLock()
    private var stored: [Call] = []

    var calls: [Call] {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    func terminate(pid: Int32, force: Bool) -> Int32 {
        lock.lock(); defer { lock.unlock() }
        stored.append(Call(pid: pid, isForced: force))
        return 0
    }
}
