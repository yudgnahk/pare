import Combine
import XCTest
@testable import PareApp
@testable import PareCore

@MainActor
private final class Heard {
    var texts: [String] = []
}

/// The list with the keyboard: the ring follows its process, and keys go through the same checks as the mouse.
@MainActor
final class ProcessKeyboardTests: XCTestCase {
    private let slack = ScreenProcess(pid: 10, name: "Slack", mb: 300)
    private let helper = ScreenProcess(pid: 11, parent: 10, name: "Helper", mb: 50)
    private let figma = ScreenProcess(pid: 20, name: "Figma", mb: 200)
    private let notes = ScreenProcess(pid: 30, name: "Notes", mb: 100)
    /// Pare itself in the fixture's quit context.
    private let locked = ScreenProcess(pid: 999, name: "Pare", mb: 400)
    private let host = UUID()

    /// Loaded, shown in one window and with the keyboard in the list. The window counts as covered, so nothing samples by itself.
    private func focused(_ processes: [ScreenProcess]) async -> (ProcessMonitorViewModel, ScreenProvider) {
        let provider = ScreenProvider(processes)
        let model = ProcessMonitorViewModel.fixture(provider)
        await model.refreshOnce()
        model.activate(host: host, visible: false)
        model.setListFocused(true, host: host)
        return (model, provider)
    }

    private func ring(_ model: ProcessMonitorViewModel) -> Int32? { model.screen.focusedRows[host]?.pid }

    private func pids(_ model: ProcessMonitorViewModel) -> [Int32] { model.screen.rows.map(\.id.pid) }

    // MARK: - Moving

    func testTheKeyboardStartsAtTheFirstRowAndOpensBranches() async {
        let (model, _) = await focused([slack, helper, figma])
        XCTAssertEqual(ring(model), 10)

        XCTAssertTrue(model.press(.right, host: host))
        XCTAssertEqual(pids(model), [10, 11, 20])
        XCTAssertTrue(model.press(.down, host: host))
        XCTAssertEqual(ring(model), 11)
        XCTAssertTrue(model.press(.left, host: host))
        XCTAssertEqual(ring(model), 10, "a leaf goes to its parent")
        XCTAssertTrue(model.press(.left, host: host))
        XCTAssertEqual(pids(model), [10, 20])
        XCTAssertEqual(ring(model), 10)
    }

    func testAMoveChangesOnlyTheRingInOnePublish() async {
        let (model, _) = await focused([slack, figma])
        let rows = model.screen.rows
        var changes = 0
        let watch = model.objectWillChange.sink { _ in changes += 1 }

        _ = model.press(.down, host: host)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(model.screen.rows, rows)

        _ = model.press(.down, host: host)
        XCTAssertEqual(changes, 1, "already at the end")
        watch.cancel()
    }

    func testEachWindowHasItsOwnRow() async {
        let (model, _) = await focused([slack, figma])
        let other = UUID()
        model.activate(host: other, visible: false)
        XCTAssertFalse(model.press(.down, host: other), "its list does not have the keyboard")

        model.setListFocused(true, host: other)
        _ = model.press(.down, host: other)

        XCTAssertEqual(ring(model), 10)
        XCTAssertEqual(model.screen.focusedRows[other], figma.id)
    }

    // MARK: - Space and Command-Delete

    func testSpaceTicksAndUnticksTheFocusedRow() async {
        let (model, _) = await focused([slack, figma])
        _ = model.press(.space, host: host)
        XCTAssertEqual(model.selection, [slack.id])
        XCTAssertNil(model.quitRequest)
        _ = model.press(.space, host: host)
        XCTAssertTrue(model.selection.isEmpty)
    }

    func testALockedRowShowsItsReasonAndTakesNoKey() async {
        let (model, _) = await focused([locked, slack])
        XCTAssertEqual(ring(model), 999)
        XCTAssertEqual(model.screen.rows.first?.lockReason, "This is Pare.")

        XCTAssertTrue(model.press(.space, host: host))
        XCTAssertTrue(model.press(.commandDelete, host: host))

        XCTAssertTrue(model.selection.isEmpty)
        XCTAssertFalse(model.isAsking)
        XCTAssertFalse(model.showsQuitBar)
    }

    func testCommandDeleteAsksAboutTheFocusedRowOrTheTicks() async {
        let (model, _) = await focused([slack, figma])
        _ = model.press(.commandDelete, host: host)
        XCTAssertEqual(model.quitRequest?.targets.map(\.name), ["Slack"])
        XCTAssertFalse(model.isQuitting, "it only asks")
        model.cancelQuestion()

        model.toggleSelection(figma.id)
        _ = model.press(.commandDelete, host: host)
        XCTAssertEqual(ring(model), 10)
        XCTAssertEqual(model.quitRequest?.targets.map(\.name), ["Figma"], "ticked rows come first")
    }

    func testCommandDeleteWaitsForARunningTask() async {
        let (model, _) = await focused([slack])
        model.busyCheck = { "Upgrading 4 packages" }

        _ = model.press(.commandDelete, host: host)

        XCTAssertFalse(model.isAsking)
        XCTAssertEqual(model.quitResult?.problems, [TaskBusyText.waiting(for: "Upgrading 4 packages")])
    }

    // MARK: - During a question

    func testAQuestionTakesNoKeyButCancel() async {
        let (model, _) = await focused([slack, helper, figma])
        model.requestQuit(only: slack.id)
        let asked = model.quitRequest

        for key in [ProcessListKey.up, .down, .left, .right, .space, .commandDelete] {
            XCTAssertTrue(model.press(key, host: host))
        }
        XCTAssertEqual(model.quitRequest, asked)
        XCTAssertEqual(ring(model), 10)
        XCTAssertTrue(model.selection.isEmpty)
        XCTAssertTrue(model.expanded.isEmpty)

        for key in [ProcessListKey.returnKey, .escape] {
            model.requestQuit(only: slack.id)
            XCTAssertTrue(model.press(key, host: host))
            XCTAssertFalse(model.isAsking)
            XCTAssertFalse(model.isQuitting, "both answer Cancel")
        }
    }

    func testEscapeClearsTheSearchThenTheTicksThenIsPassedOn() async {
        let (model, _) = await focused([slack, figma])
        model.toggleSelection(figma.id)
        model.query = "figma"
        XCTAssertEqual(ring(model), 20)

        XCTAssertTrue(model.press(.escape, host: host))
        XCTAssertEqual(model.query, "")
        XCTAssertEqual(ring(model), 20, "the same process in the whole list")
        XCTAssertTrue(model.press(.escape, host: host))
        XCTAssertTrue(model.selection.isEmpty)
        XCTAssertFalse(model.press(.escape, host: host))
    }

    // MARK: - Samples and filters

    func testAnEndedProcessGivesTheRingToTheNextRowInTheSamePublish() async {
        let (model, provider) = await focused([slack, figma, notes])
        _ = model.press(.down, host: host)
        XCTAssertEqual(ring(model), 20)
        provider.set([slack, notes])
        var changes = 0
        let watch = model.objectWillChange.sink { _ in changes += 1 }

        await model.refreshOnce()

        XCTAssertEqual(changes, 1)
        XCTAssertEqual(ring(model), 30)
        _ = model.press(.space, host: host)
        XCTAssertEqual(model.selection, [notes.id], "the key acts on the row with the ring")
        watch.cancel()
    }

    func testAReusedPidIsAnotherProcess() async {
        let (model, provider) = await focused([slack, figma])
        provider.set([ScreenProcess(pid: 10, name: "Other", mb: 300, start: 2), figma])

        await model.refreshOnce()

        XCTAssertEqual(ring(model), 20)
    }

    func testAFilterMovesTheRingToARowThatIsLeft() async {
        let (model, _) = await focused([slack, figma, notes])
        model.query = "notes"
        XCTAssertEqual(ring(model), 30)

        model.query = "nothing like it"
        XCTAssertNil(ring(model))
        _ = model.press(.commandDelete, host: host)
        _ = model.press(.space, host: host)
        XCTAssertFalse(model.isAsking)
        XCTAssertTrue(model.selection.isEmpty, "no ring, no target")

        model.query = ""
        XCTAssertEqual(ring(model), 30)
    }

    func testClosingABranchByMouseKeepsTheRingOnIt() async {
        let (model, _) = await focused([slack, helper, figma])
        _ = model.press(.right, host: host)
        _ = model.press(.down, host: host)
        XCTAssertEqual(ring(model), 11)

        model.toggle(slack.id)

        XCTAssertEqual(ring(model), 10)
    }

    // MARK: - Order

    func testTheOrderHoldsWhileTheListHasTheKeyboard() async {
        let (model, provider) = await focused([slack, figma])
        _ = model.press(.down, host: host)
        provider.set([slack, ScreenProcess(pid: 20, name: "Figma", mb: 900)])

        await model.refreshOnce()
        XCTAssertEqual(pids(model), [10, 20])
        XCTAssertEqual(ring(model), 20)

        model.setListFocused(false, host: host)
        XCTAssertFalse(model.isOrderFrozen)
        XCTAssertNil(ring(model))
        XCTAssertFalse(model.press(.space, host: host), "no ring, no key")
        await model.refreshOnce()
        XCTAssertEqual(pids(model), [20, 10])

        model.setListFocused(true, host: host)
        XCTAssertEqual(ring(model), 20, "back on the same process")
    }

    func testLeavingTheTabLetsGoAndALateReportCannotTakeItBack() async {
        let (model, _) = await focused([slack, figma])
        XCTAssertTrue(model.isOrderFrozen)

        model.deactivate(host: host)
        XCTAssertFalse(model.isOrderFrozen)
        XCTAssertTrue(model.rowFocus.isEmpty)
        XCTAssertTrue(model.screen.focusedRows.isEmpty)

        model.setListFocused(true, host: host)
        XCTAssertFalse(model.isOrderFrozen)
        XCTAssertFalse(model.press(.space, host: host))
    }

    // MARK: - VoiceOver

    func testOnlyAChangedSeverityOfTheVerdictIsAnnounced() {
        let model = ProcessMonitorViewModel.fixture()
        let heard = Heard()
        model.announce = { heard.texts.append($0) }
        func sample(_ pressure: MemoryPressure) {
            let reading = SystemVitalsReading(memoryTotalBytes: 16 << 30, memoryPressure: pressure, swapUsedBytes: 0)
            model.applySnapshotTree(ScreenProcess.tree([slack]), expanded: [], readings: [reading])
        }

        sample(.normal)
        sample(.normal)
        XCTAssertTrue(heard.texts.isEmpty, "the first reading is no change, and an equal one is no news")

        sample(.warning)
        sample(.warning)
        XCTAssertEqual(heard.texts, ["Memory is under pressure. No single app stands out."])

        sample(.normal)
        XCTAssertEqual(heard.texts.last, "All normal. Nothing needs quitting.")
        XCTAssertEqual(heard.texts.count, 2)
    }
}
