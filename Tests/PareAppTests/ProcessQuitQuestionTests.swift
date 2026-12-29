import XCTest
@testable import PareApp
@testable import PareCore

@MainActor
private final class Heard {
    var texts: [String] = []
}

/// One question at a time, what counts as Cancel, and how long a result stays.
@MainActor
final class ProcessQuitQuestionTests: XCTestCase {
    private let slack = ScreenProcess(pid: 10, name: "Slack", mb: 300)
    private let helper = ScreenProcess(pid: 11, parent: 10, name: "Helper", mb: 50)
    private let figma = ScreenProcess(pid: 20, name: "Figma", mb: 200)

    private func loaded(_ processes: [ScreenProcess]) async -> (ProcessMonitorViewModel, ScreenProvider) {
        let provider = ScreenProvider(processes)
        let model = ProcessMonitorViewModel.fixture(provider)
        await model.refreshOnce()
        return (model, provider)
    }

    private func target(_ process: ScreenProcess) -> ProcessQuitRequest.Target {
        .init(id: process.id, name: process.name)
    }

    private func result(_ process: ScreenProcess, _ problem: ProcessQuitProblem?) -> ProcessQuitResult {
        ProcessQuitResult().adding([.init(target: target(process), problem: problem)])
    }

    // MARK: - One question

    func testASecondRequestLeavesTheOpenQuestionAlone() async {
        let (model, _) = await loaded([slack, figma])
        model.requestQuit(only: slack.id)
        let asked = model.quitRequest

        model.requestQuit(only: figma.id)
        XCTAssertEqual(model.quitRequest, asked)

        model.quitRequest = nil
        model.update { $0.forceQuitRequest = $0.makeRequest(targets: [self.target(self.slack)]) }
        model.requestQuit(only: figma.id)
        XCTAssertNil(model.quitRequest, "nor over a force quit question")
    }

    func testARowsQuitLeavesTheTicksAlone() async {
        let (model, _) = await loaded([slack, figma])
        model.toggleSelection(figma.id)

        model.requestQuit(only: slack.id)
        XCTAssertEqual(model.quitRequest?.targets, [target(slack)])
        XCTAssertEqual(model.selection, [figma.id])
        XCTAssertEqual(model.screen.rows.filter(\.isQuitTarget).map(\.id), [slack.id], "the row in question is marked")

        model.cancelQuestion()
        XCTAssertEqual(model.selection, [figma.id])
        XCTAssertEqual(model.screen.quitBar, .selected(names: ["Figma"], memoryBytes: 200 << 20))
    }

    func testTheQuestionCountsABranchOnceAndKnowsItsChildren() async {
        let (model, _) = await loaded([slack, helper, figma])
        model.toggleSelection(slack.id)
        model.toggleSelection(helper.id)
        model.requestQuit()
        XCTAssertEqual(model.quitRequest?.memoryBytes, 350 << 20)
        XCTAssertEqual(model.quitRequest?.residentBytes, 350 << 20)
        XCTAssertEqual(model.quitRequest?.hasChildren, true)

        model.cancelQuestion()
        model.requestQuit(only: figma.id)
        XCTAssertEqual(model.quitRequest?.hasChildren, false)
    }

    func testTicksHiddenByASearchAreNamed() async {
        let (model, _) = await loaded([slack, figma])
        model.toggleSelection(slack.id)
        model.toggleSelection(figma.id)
        model.query = "figma"

        XCTAssertEqual(model.screen.quitBar, .selected(names: ["Slack", "Figma"], memoryBytes: 500 << 20))
        model.requestQuit()
        XCTAssertEqual(model.quitRequest?.targets.map(\.name), ["Slack", "Figma"])
    }

    // MARK: - Cancel

    func testAClickOnARowOnlyCancels() async {
        let (model, _) = await loaded([slack, helper, figma])

        model.requestQuit(only: slack.id)
        model.toggleSelection(figma.id)
        XCTAssertNil(model.quitRequest)
        XCTAssertTrue(model.selection.isEmpty, "the click that cancels ticks nothing")

        model.requestQuit(only: slack.id)
        model.toggle(slack.id)
        XCTAssertNil(model.quitRequest)
        XCTAssertTrue(model.expanded.isEmpty, "nor does it open a branch")

        model.toggle(slack.id)
        XCTAssertEqual(model.expanded, [slack.id], "the next click works")
    }

    func testLeavingTheTabCancelsAndEndsTheResult() async {
        let (model, _) = await loaded([slack, figma])
        let first = UUID()
        let second = UUID()
        model.activate(host: first, visible: false)
        model.activate(host: second, visible: false)
        model.quitResult = result(figma, .stillRunning)
        model.update { $0.forceQuitRequest = $0.makeRequest(targets: [self.target(self.figma)]) }

        model.deactivate(host: UUID())
        XCTAssertTrue(model.isAsking, "a window that never showed the tab does not answer")

        model.deactivate(host: first)
        XCTAssertFalse(model.isAsking)
        XCTAssertNotNil(model.quitResult, "another window still shows it")

        model.deactivate(host: second)
        XCTAssertNil(model.quitResult)
        XCTAssertFalse(model.isQuitting)
    }

    func testEscapeAnswersTheQuestionThenClearsTheSearchThenTheTicks() async {
        let (model, _) = await loaded([slack, figma])
        model.toggleSelection(slack.id)
        model.query = "slack"
        model.requestQuit()

        model.escape()
        XCTAssertFalse(model.isAsking)
        XCTAssertEqual(model.query, "slack")
        model.escape()
        XCTAssertEqual(model.query, "")
        XCTAssertEqual(model.selection, [slack.id])
        model.escape()
        XCTAssertTrue(model.selection.isEmpty)
    }

    // MARK: - Result

    func testAResultStaysThroughSamplesUntilDoneOrANewTick() async {
        let (model, provider) = await loaded([slack, figma])
        model.quitResult = result(figma, .stillRunning)

        provider.set([slack])
        await model.refreshOnce()
        XCTAssertEqual(model.quitResult, result(figma, .stillRunning), "a sample never takes a result away")

        model.dismissQuitResult()
        XCTAssertFalse(model.showsQuitBar)

        model.quitResult = result(figma, nil)
        model.toggleSelection(slack.id)
        XCTAssertNil(model.quitResult)
        XCTAssertEqual(model.screen.quitBar, .selected(names: ["Slack"], memoryBytes: 300 << 20))
    }

    func testATickDuringAForceQuitKeepsWhatTheFirstQuitDid() async {
        let (model, _) = await loaded([slack, figma])
        model.quitResult = result(figma, .stillRunning)
        model.update { $0.quitting = ProcessQuitProgress(targets: [self.target(self.figma)], isForced: true) }

        model.toggleSelection(slack.id)
        model.dismissQuitResult()

        XCTAssertEqual(model.quitResult, result(figma, .stillRunning))
        XCTAssertEqual(model.selection, [slack.id])
    }

    func testAForceQuitTargetThatExitsLeavesTheQuestionAndCountsAsQuit() async {
        let (model, provider) = await loaded([slack, figma])
        model.quitResult = ProcessQuitResult().adding([
            .init(target: target(slack), problem: .stillRunning), .init(target: target(figma), problem: .stillRunning)
        ])
        model.update { $0.forceQuitRequest = $0.makeRequest(targets: [self.target(self.slack), self.target(self.figma)]) }

        provider.set([slack])
        await model.refreshOnce()

        XCTAssertEqual(model.forceQuitRequest?.targets.map(\.name), ["Slack"])
        XCTAssertEqual(model.quitResult?.quitNames, ["Figma"], "asked before, so gone means it quit")
        XCTAssertEqual(model.quitResult?.problems, ["Slack is still running."])
    }

    // MARK: - VoiceOver

    func testAQuestionAndAResultAreAnnouncedOnceAndASampleNever() async {
        let (model, provider) = await loaded([slack, figma])
        let heard = Heard()
        model.announce = { heard.texts.append($0) }
        model.toggleSelection(slack.id)
        model.toggleSelection(figma.id)
        XCTAssertTrue(heard.texts.isEmpty)

        model.requestQuit()
        XCTAssertEqual(heard.texts.count, 1)
        XCTAssertTrue(heard.texts.first?.hasPrefix("Quit Slack and Figma?") == true)

        provider.set([slack])
        await model.refreshOnce()
        await model.refreshOnce()
        XCTAssertEqual(heard.texts.count, 1, "the question only got shorter")

        provider.set([])
        await model.refreshOnce()
        await model.refreshOnce()
        XCTAssertEqual(heard.texts.last, "Nothing was quit. Slack is no longer running.")
        XCTAssertEqual(heard.texts.count, 2)
    }
}
