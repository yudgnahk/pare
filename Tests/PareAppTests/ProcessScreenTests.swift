import Combine
import XCTest
@testable import PareApp
@testable import PareCore

/// One publish per sample, held row order, search, and what a sample does to an open quit question.
@MainActor
final class ProcessScreenTests: XCTestCase {
    private let slack = ScreenProcess(pid: 10, name: "Slack", mb: 300)
    private let figma = ScreenProcess(pid: 20, name: "Figma", mb: 200)

    private func pids(_ model: ProcessMonitorViewModel) -> [Int32] {
        model.screen.rows.map(\.id.pid)
    }

    private func barTexts(_ model: ProcessMonitorViewModel) -> [String] {
        guard let state = model.screen.quitBar else { return [] }
        let bar = ProcessQuitBarModel(state)
        return [bar.title, bar.detail].compactMap { $0 }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        var tries = 0
        while !condition(), tries < 400 {
            try? await Task.sleep(nanoseconds: 5_000_000)
            tries += 1
        }
    }

    // MARK: - One publish

    func testASamplePublishesVitalsAndTreeOnce() async {
        let provider = ScreenProvider([slack, figma])
        let model = ProcessMonitorViewModel.fixture(provider, vitals: SystemVitalsMonitor(sampler: ScreenSampler()))
        await model.refreshOnce()
        model.toggleSelection(figma.id)
        model.toggle(figma.id)
        model.requestQuit()
        provider.set([slack])
        var changes = 0
        let watch = model.objectWillChange.sink { _ in changes += 1 }

        await model.refreshOnce()

        XCTAssertEqual(changes, 1, "pruning the tick, the open row and the question is part of the same publish")
        XCTAssertEqual(model.screen.vitals?.swapUsedBytes, 2 << 20)
        XCTAssertEqual(model.screen.history.points.count, 2)
        XCTAssertEqual(pids(model), [10])
        watch.cancel()
    }

    func testTheQuitPolicyRunsOffTheMainThread() async {
        let offMain = expectation(description: "the policy's context is read off the main thread")
        let model = ProcessMonitorViewModel.fixture(ScreenProvider([slack]), onContext: {
            if pthread_main_np() == 0 { offMain.fulfill() }
        })

        await model.refreshOnce()

        await fulfillment(of: [offMain], timeout: 1)
        XCTAssertEqual(model.eligibility.count, 1, "judged and published in the same sample")
    }

    func testAFailedReadStillShowsFreshVitals() async {
        let provider = ScreenProvider([slack])
        let model = ProcessMonitorViewModel.fixture(provider, vitals: SystemVitalsMonitor(sampler: ScreenSampler()))
        await model.refreshOnce()
        provider.set(nil)
        var changes = 0
        let watch = model.objectWillChange.sink { _ in changes += 1 }

        await model.refreshOnce()

        XCTAssertEqual(changes, 1)
        XCTAssertEqual(model.screen.loadState, .error("Can't read processes. Retrying."))
        XCTAssertEqual(model.screen.vitals?.swapUsedBytes, 2 << 20)
        XCTAssertEqual(pids(model), [10], "the last tree stays on screen")
        watch.cancel()
    }

    func testHealthReadsTheDiskAtEachSample() async {
        let model = ProcessMonitorViewModel.fixture()
        model.volumeUsage = { VolumeUsage(name: "HD", totalBytes: 1_000, availableBytes: 0) }

        model.applySnapshotTree(ScreenProcess.tree([slack]), expanded: [])

        XCTAssertEqual(model.inputs.volume?.availableBytes, 0)
        XCTAssertEqual(model.screen.health.title, "All normal", "low disk alone gives no verdict")
    }

    // MARK: - Order

    func testOrderHoldsWhileTickedAndSortsAgainAfterwards() async {
        let provider = ScreenProvider([slack, figma])
        let model = ProcessMonitorViewModel.fixture(provider)
        await model.refreshOnce()
        XCTAssertEqual(pids(model), [10, 20])

        model.toggleSelection(slack.id)
        provider.set([slack, ScreenProcess(pid: 20, name: "Figma", mb: 900), ScreenProcess(pid: 30, name: "Notes", mb: 500)])
        await model.refreshOnce()
        XCTAssertEqual(pids(model), [10, 20, 30], "old rows keep their place, new ones follow")
        XCTAssertEqual(model.screen.rows[1].memoryText, ProcessFormat.memory(900 << 20), "values still update")

        model.toggleSelection(slack.id)
        XCTAssertEqual(pids(model), [10, 20, 30], "nothing moves on the click itself")
        await model.refreshOnce()
        XCTAssertEqual(pids(model), [20, 30, 10])
    }

    func testOrderHoldsUnderThePointerTheKeyboardAndAQuestion() async {
        let model = ProcessMonitorViewModel.fixture(ScreenProvider([slack, figma]))
        let host = UUID()
        await model.refreshOnce()
        model.setAiming(true, at: .pointer, host: host)
        XCTAssertFalse(model.isOrderFrozen, "a window not showing the tab cannot hold the order")

        model.activate(host: host, visible: false)
        for aim in [ProcessMonitorViewModel.ListAim.pointer, .keyboard] {
            model.setAiming(true, at: aim, host: host)
            XCTAssertTrue(model.isOrderFrozen)
            model.setAiming(false, at: aim, host: host)
            XCTAssertFalse(model.isOrderFrozen)
        }

        model.setAiming(true, at: .pointer, host: host)
        model.deactivate(host: host)
        XCTAssertFalse(model.isOrderFrozen, "leaving the tab lets go")

        model.requestQuit(only: slack.id)
        XCTAssertTrue(model.isOrderFrozen)
        model.quitRequest = nil
        XCTAssertFalse(model.isOrderFrozen)
    }

    func testChoosingASortAppliesAtOnceEvenWhileHeld() {
        let model = ProcessMonitorViewModel.fixture()
        let busyFigma = ScreenProcess(pid: 20, name: "Figma", mb: 200, cpu: 80)
        let calmSlack = ScreenProcess(pid: 10, name: "Slack", mb: 300, cpu: 1)
        model.applySnapshotTree(ScreenProcess.tree([calmSlack, busyFigma]), expanded: [])
        XCTAssertEqual(model.screen.sort, .memory)
        XCTAssertEqual(pids(model), [10, 20])

        model.toggleSelection(slack.id)
        model.sort = .cpu

        XCTAssertEqual(model.screen.sort, .cpu)
        XCTAssertEqual(pids(model), [20, 10])
    }

    // MARK: - Selection mode

    func testATickOrAnOpenQuestionShowsEveryRowsControl() async {
        let model = ProcessMonitorViewModel.fixture(ScreenProvider([slack, figma]))
        await model.refreshOnce()
        XCTAssertFalse(model.screen.isSelecting)

        model.toggleSelection(slack.id)
        XCTAssertTrue(model.screen.isSelecting)
        model.toggleSelection(slack.id)
        XCTAssertFalse(model.screen.isSelecting)

        model.requestQuit(only: slack.id)
        XCTAssertTrue(model.screen.isSelecting)
        XCTAssertTrue(model.selection.isEmpty, "a question about one row ticks nothing")
        model.quitRequest = nil
        XCTAssertFalse(model.screen.isSelecting)

        model.forceQuitRequest = ProcessQuitRequest(targets: [.init(id: slack.id, name: "Slack")], memoryBytes: 1, residentBytes: 1)
        XCTAssertTrue(model.screen.isSelecting)
    }

    func testReadingsWithoutAProcessListStillFillTheHealthCard() async {
        let provider = ScreenProvider()
        provider.set(nil)
        let blind = ProcessMonitorViewModel.fixture(provider)
        await blind.refreshOnce()
        XCTAssertFalse(blind.screen.hasReadings)

        let model = ProcessMonitorViewModel.fixture(provider, vitals: SystemVitalsMonitor(sampler: ScreenSampler()))
        await model.refreshOnce()
        XCTAssertTrue(model.screen.hasReadings)
        XCTAssertEqual(model.screen.processCount, 0)
        XCTAssertEqual(model.screen.loadState, .error("Can't read processes. Retrying."))
    }

    // MARK: - Search

    func testSearchLeavesTicksAndOpenRowsAlone() async {
        let helper = ScreenProcess(pid: 11, parent: 10, name: "Helper", mb: 50)
        let model = ProcessMonitorViewModel.fixture(ScreenProvider([slack, helper, figma]))
        await model.refreshOnce()
        model.toggleSelection(slack.id)

        model.query = "figma"
        await model.refreshOnce()

        XCTAssertEqual(pids(model), [20])
        XCTAssertEqual(model.selection, [slack.id], "a hidden tick stays")
        XCTAssertEqual(model.screen.selectedBytes, 350 << 20)
        XCTAssertEqual(model.screen.search, ProcessScreenModel.Search(matchCount: 1, footprintBytes: 200 << 20))
        XCTAssertEqual(model.screen.countText, "1 of 3 · \(ProcessFormat.memory(200 << 20))")

        model.query = "helper"
        XCTAssertEqual(pids(model), [10, 11], "the parent of a match is opened")
        XCTAssertEqual(model.screen.rows.map(\.isSearchContext), [true, false])
        model.toggle(slack.id)
        XCTAssertEqual(pids(model), [10])

        model.query = " "
        XCTAssertNil(model.screen.search)
        XCTAssertEqual(model.screen.countText, "3 processes")
        XCTAssertEqual(pids(model), [10, 20], "the tree is as it was before the search")
        XCTAssertTrue(model.expanded.isEmpty)
    }

    func testAMatchStartsClosedAndCanBeOpened() {
        let helper = ScreenProcess(pid: 11, parent: 10, name: "Helper", mb: 50)
        let model = ProcessMonitorViewModel.fixture()
        model.applySnapshotTree(ScreenProcess.tree([slack, helper]), expanded: [slack.id])

        model.query = "slack"
        XCTAssertEqual(pids(model), [10])
        model.toggle(slack.id)
        XCTAssertEqual(pids(model), [10, 11])
    }

    func testThePolicySeesTheWholeTreeWhileSearching() {
        let agent = PaseoAgentInfo(id: UUID(), cwd: "/u/shop", lastStatus: "running", lastActivityAt: nil)
        let tree = ScreenProcess.tree([
            slack,
            ScreenProcess(pid: 11, parent: 10, name: "Helper", mb: 50),
            ScreenProcess(pid: 12, parent: 10, name: "Claude Code", mb: 50, agent: agent)
        ])
        let model = ProcessMonitorViewModel.fixture()
        model.query = "helper"

        model.applySnapshotTree(tree, expanded: [])

        XCTAssertEqual(pids(model), [10, 11], "the agent is not on screen")
        XCTAssertEqual(model.eligibility[slack.id], .blocked(.runsPaseoAgents))
        model.toggleSelection(slack.id)
        model.requestQuit(only: slack.id)
        XCTAssertTrue(model.selection.isEmpty)
        XCTAssertNil(model.quitRequest)
    }

    // MARK: - An open question

    func testATargetThatLeavesDropsOutOfTheQuestion() async {
        let provider = ScreenProvider([slack, figma])
        let model = ProcessMonitorViewModel.fixture(provider)
        await model.refreshOnce()
        model.toggleSelection(slack.id)
        model.toggleSelection(figma.id)
        model.requestQuit()
        let asked = model.quitRequest?.id

        provider.set([slack])
        await model.refreshOnce()
        XCTAssertEqual(model.quitRequest?.targets.map(\.name), ["Slack"])
        XCTAssertEqual(model.quitRequest?.memoryBytes, 300 << 20)
        XCTAssertEqual(model.quitRequest?.id, asked, "still the same question")
        XCTAssertNil(model.quitResult)

        provider.set([])
        await model.refreshOnce()
        XCTAssertNil(model.quitRequest)
        XCTAssertEqual(barTexts(model), ["Nothing was quit", "Slack is no longer running."])
    }

    func testATargetThatBecomesBlockedClosesTheQuestionWithTheReason() {
        let model = ProcessMonitorViewModel.fixture()
        model.applySnapshotTree(ScreenProcess.tree([slack]), expanded: [])
        model.requestQuit(only: slack.id)
        XCTAssertNotNil(model.quitRequest)

        let agent = PaseoAgentInfo(id: UUID(), cwd: "/u/shop", lastStatus: "running", lastActivityAt: nil)
        model.applySnapshotTree(
            ScreenProcess.tree([slack, ScreenProcess(pid: 12, parent: 10, name: "Claude Code", agent: agent)]), expanded: []
        )

        XCTAssertNil(model.quitRequest)
        XCTAssertEqual(barTexts(model), ["Nothing was quit", "Slack: Paseo agents run under it."])
    }

    func testAForceQuitTargetThatExitedCountsAsQuit() async {
        let provider = ScreenProvider([slack])
        let model = ProcessMonitorViewModel.fixture(provider)
        await model.refreshOnce()
        model.forceQuitRequest = ProcessQuitRequest(targets: [.init(id: slack.id, name: "Slack")], memoryBytes: 300 << 20, residentBytes: 1)

        await model.refreshOnce()
        XCTAssertNotNil(model.forceQuitRequest)

        provider.set([])
        await model.refreshOnce()
        XCTAssertNil(model.forceQuitRequest)
        XCTAssertEqual(barTexts(model), ["Quit Slack"])
    }

    // MARK: - Intervals

    func testTheSlowIntervalKeepsTheBaselines() {
        XCTAssertEqual(ProcessMonitorViewModel.activeIntervalNanos, 3_000_000_000)
        XCTAssertEqual(ProcessMonitorViewModel.inactiveIntervalNanos, 8_000_000_000)
        XCTAssertLessThan(ProcessMonitorViewModel.inactiveIntervalNanos, ProcessMonitor.maxBaselineAgeNanos)
        XCTAssertLessThan(ProcessMonitorViewModel.inactiveIntervalNanos, SystemVitalsMonitor.maxBaselineAgeNanos)
    }

    func testThePauseDependsOnWhichAppIsInFront() async {
        for (isActive, expected) in [(true, ProcessMonitorViewModel.activeIntervalNanos), (false, ProcessMonitorViewModel.inactiveIntervalNanos)] {
            let clock = ScreenClock()
            let model = ProcessMonitorViewModel.fixture(isActive: isActive, clock: clock)
            let host = UUID()
            model.activate(host: host, visible: true)

            await waitUntil { !clock.pauses.isEmpty }

            XCTAssertEqual(clock.pauses, [expected])
            model.deactivate(host: host)
        }
    }

    func testComingToTheFrontSamplesAtOnceWhenTheLastSampleIsOld() async {
        let clock = ScreenClock()
        let provider = ScreenProvider([slack])
        let model = ProcessMonitorViewModel.fixture(provider, isActive: false, clock: clock)
        let host = UUID()
        model.activate(host: host, visible: true)
        await waitUntil { clock.pauses.count == 1 }

        clock.advance(4_000_000_000)
        model.setAppActive(true)
        await waitUntil { clock.pauses.count == 2 }

        XCTAssertEqual(provider.reads, 2)
        XCTAssertEqual(clock.pauses, [8_000_000_000, 3_000_000_000])
        model.deactivate(host: host)
    }

    func testComingToTheFrontWaitsOnlyTheRestOfTheShortInterval() async {
        let clock = ScreenClock()
        let provider = ScreenProvider([slack])
        let model = ProcessMonitorViewModel.fixture(provider, isActive: false, clock: clock)
        let host = UUID()
        model.activate(host: host, visible: true)
        await waitUntil { clock.pauses.count == 1 }

        clock.advance(1_000_000_000)
        model.setAppActive(true)
        await waitUntil { clock.pauses.count == 2 }

        XCTAssertEqual(provider.reads, 1)
        XCTAssertEqual(clock.pauses, [8_000_000_000, 2_000_000_000])
        model.deactivate(host: host)
    }
}
