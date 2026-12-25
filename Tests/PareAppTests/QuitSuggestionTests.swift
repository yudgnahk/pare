import Combine
import XCTest
@testable import PareApp
@testable import PareCore

/// Which apps the health card offers, when, and what its `Select` does.
@MainActor
final class QuitSuggestionTests: XCTestCase {
    private let xcode = ScreenProcess(pid: 10, name: "Xcode", mb: 900)
    private let figma = ScreenProcess(pid: 20, name: "Figma", mb: 700)
    private let slack = ScreenProcess(pid: 30, name: "Slack", mb: 600)

    private func loaded(
        _ processes: [ScreenProcess], sampler: ScreenSampler = ScreenSampler(pressureLevel: 2)
    ) async -> (ProcessMonitorViewModel, ScreenProvider) {
        let provider = ScreenProvider(processes)
        let model = ProcessMonitorViewModel.fixture(provider, vitals: SystemVitalsMonitor(sampler: sampler))
        await model.refreshOnce()
        return (model, provider)
    }

    private func offered(_ model: ProcessMonitorViewModel) -> [Int32] {
        model.screen.suggestions.map(\.id.pid)
    }

    private func picked(_ processes: [ScreenProcess], _ eligibility: [ProcessID: ProcessQuitEligibility]) -> [Int32] {
        QuitSuggestions.pick(in: ScreenProcess.tree(processes), eligibility: eligibility).map(\.pid)
    }

    private func allowed(_ processes: [ScreenProcess]) -> [ProcessID: ProcessQuitEligibility] {
        Dictionary(uniqueKeysWithValues: processes.map { ($0.id, ProcessQuitEligibility.allowed) })
    }

    // MARK: - Who

    func testOnlyAllowedTopLevelAppsOfHalfAGigabyteQualify() {
        let big = ScreenProcess(pid: 1_000, name: "Big", mb: 500)
        let small = ScreenProcess(pid: 1_001, name: "Small", mb: 499)
        let agent = ScreenProcess(pid: 1_002, name: "Agent", mb: 900)
        let blocked = ScreenProcess(pid: 1_003, name: "Blocked", mb: 900)
        let unjudged = ScreenProcess(pid: 1_004, name: "Unjudged", mb: 900)
        let server = ScreenProcess(pid: 1_005, name: "server", mb: 900, binary: "/opt/tools/bin/server")
        let child = ScreenProcess(pid: 1_006, parent: 1_000, name: "Child", mb: 900)
        let all = [big, small, agent, blocked, unjudged, server, child]
        var eligibility = allowed(all)
        eligibility[agent.id] = .viaPaseo(agentID: nil)
        eligibility[blocked.id] = .blocked(.paseo)
        eligibility[unjudged.id] = nil

        XCTAssertEqual(picked(all, eligibility), [1_000])
    }

    func testABranchCountsWithItsChildren() {
        let app = ScreenProcess(pid: 10, name: "Editor", mb: 300)
        let helper = ScreenProcess(pid: 11, parent: 10, name: "Helper", mb: 300)

        XCTAssertEqual(picked([app, helper], allowed([app, helper])), [10])
    }

    func testQuietOnesComeFirstLongestFirstThenByMemoryAndOnlyThree() {
        let heavy = ScreenProcess(pid: 10, name: "Heavy", mb: 4_000)
        let briefly = ScreenProcess(pid: 20, name: "Briefly", mb: 3_000, quiet: 119)
        let quiet = ScreenProcess(pid: 30, name: "Quiet", mb: 600, quiet: 600)
        let longer = ScreenProcess(pid: 40, name: "Longer", mb: 500, quiet: 3_000)
        let all = [heavy, briefly, quiet, longer]

        XCTAssertEqual(picked(all, allowed(all)), [40, 30, 10])
    }

    func testAChipShowsQuietTimeElseCPUAndTheMemory() {
        let quiet = ScreenProcess(pid: 10, name: "Xcode", mb: 900, cpu: 0, quiet: 2_820)
        let busy = ScreenProcess(pid: 20, name: "Figma", mb: 700, cpu: 6.6)
        let fresh = ScreenProcess(pid: 30, name: "Slack", mb: 600)

        let chips = ScreenProcess.tree([quiet, busy, fresh]).roots.map { QuitSuggestion($0, isSelected: false) }

        XCTAssertEqual(chips.map(\.evidence), ["quiet 47 min", "CPU 6.6%", nil])
        XCTAssertEqual(chips.first?.memoryText, ProcessFormat.memory(900 << 20))
    }

    // MARK: - When

    func testAppsAreOfferedUnderMemoryPressureAndNothingIsTicked() async {
        let (model, _) = await loaded([xcode, figma, slack])

        XCTAssertEqual(offered(model), [10, 20, 30])
        XCTAssertTrue(model.selection.isEmpty)
    }

    func testNothingIsOfferedOnACalmMac() async {
        let (model, _) = await loaded([xcode], sampler: ScreenSampler())

        XCTAssertEqual(offered(model), [])
    }

    func testNothingIsOfferedUnderAHeatVerdict() async {
        let (model, _) = await loaded([xcode], sampler: ScreenSampler(pressureLevel: 2, thermal: .critical))

        XCTAssertEqual(model.screen.health.title, "Your Mac is running hot")
        XCTAssertEqual(offered(model), [])
    }

    func testNothingIsOfferedUnderABusyCPUVerdict() async {
        let (model, _) = await loaded([xcode], sampler: ScreenSampler(isCPUBusy: true))
        for _ in 0..<3 { await model.refreshOnce() }

        XCTAssertEqual(model.screen.health.title, "CPU is busy")
        XCTAssertEqual(offered(model), [])
    }

    // MARK: - Holding

    func testAnEndedAppLeavesAtOnceAndNothingIsAddedOrReorderedWhileHeld() async {
        let (model, provider) = await loaded([xcode, figma, slack])
        let host = UUID()
        model.activate(host: host, visible: false)
        model.setAiming(true, at: .suggestions, host: host)
        let mail = ScreenProcess(pid: 40, name: "Mail", mb: 2_000)
        provider.set([xcode, ScreenProcess(pid: 30, name: "Slack", mb: 3_000), mail])

        await model.refreshOnce()
        XCTAssertEqual(offered(model), [10, 30])

        model.setAiming(false, at: .suggestions, host: host)
        await model.refreshOnce()
        XCTAssertEqual(offered(model), [30, 40, 10])
    }

    func testAnAppThatMayNoLongerBeQuitLeavesAHeldList() async {
        let (model, provider) = await loaded([xcode, figma])
        model.toggleSelection(figma.id)
        // Pare now runs under Xcode, which blocks it.
        provider.set([xcode, figma, ScreenProcess(pid: 999, parent: 10, name: "Tool", mb: 10)])

        await model.refreshOnce()

        XCTAssertEqual(offered(model), [20])
    }

    func testOfferedAppsStayWhileSomethingIsTickedAfterPressureEnds() async {
        let sampler = ScreenSampler(pressureLevel: 2)
        let (model, _) = await loaded([xcode, figma], sampler: sampler)
        model.selectSuggestion(xcode.id)
        sampler.setPressure(1)

        await model.refreshOnce()
        XCTAssertEqual(offered(model), [10, 20])

        model.clearSelection()
        await model.refreshOnce()
        XCTAssertEqual(offered(model), [])
    }

    func testASampleWithSuggestionsStillPublishesOnce() async {
        let (model, provider) = await loaded([xcode, figma])
        provider.set([xcode])
        var changes = 0
        let watch = model.objectWillChange.sink { _ in changes += 1 }

        await model.refreshOnce()

        XCTAssertEqual(changes, 1)
        XCTAssertEqual(offered(model), [10])
        watch.cancel()
    }

    // MARK: - Select

    func testSelectTicksThatRowAndAsksNothing() async {
        let (model, _) = await loaded([xcode, figma])

        model.selectSuggestion(figma.id)

        XCTAssertEqual(model.selection, [figma.id])
        XCTAssertNil(model.quitRequest)
        XCTAssertFalse(model.isQuitting)
        XCTAssertEqual(model.screen.suggestions.map(\.isSelected), [false, true])
    }

    func testSelectingAgainNeverUnticks() async {
        let (model, _) = await loaded([xcode])

        model.selectSuggestion(xcode.id)
        model.selectSuggestion(xcode.id)

        XCTAssertEqual(model.selection, [xcode.id])
    }

    func testSelectUnderAnOpenQuestionOnlyCancels() async {
        let (model, _) = await loaded([xcode, figma])
        model.requestQuit(only: xcode.id)

        model.selectSuggestion(figma.id)

        XCTAssertNil(model.quitRequest)
        XCTAssertTrue(model.selection.isEmpty)
    }

    func testSelectEndsASearchThatHidesTheRow() async {
        let (model, _) = await loaded([xcode, figma])
        model.query = "xcode"

        model.selectSuggestion(figma.id)

        XCTAssertEqual(model.query, "")
        XCTAssertEqual(model.screen.rows.map(\.id.pid), [10, 20])
        XCTAssertEqual(model.selection, [figma.id])
    }

    func testSelectKeepsASearchThatShowsTheRow() async {
        let (model, _) = await loaded([xcode, figma])
        model.query = "figma"

        model.selectSuggestion(figma.id)

        XCTAssertEqual(model.query, "figma")
    }
}
