import Combine
import XCTest
@testable import PareApp
@testable import PareCore

/// The macOS line with the keyboard, and the ring when macOS's rows come and go.
@MainActor
final class ProcessMacOSKeyboardTests: XCTestCase {
    private let trustd = ScreenProcess(pid: 40, name: "trustd", mb: 500, binary: "/usr/libexec/trustd")
    private let slack = ScreenProcess(pid: 10, name: "Slack", mb: 300)
    private let helper = ScreenProcess(pid: 11, parent: 10, name: "helperd", mb: 20, binary: "/usr/libexec/helperd")
    private let figma = ScreenProcess(pid: 20, name: "Figma", mb: 200)
    private let host = UUID()

    /// Loaded, shown in one covered window and with the keyboard in the list.
    private func focused(_ processes: [ScreenProcess]) async -> ProcessMonitorViewModel {
        let model = ProcessMonitorViewModel.fixture(ScreenProvider(processes))
        await model.refreshOnce()
        model.activate(host: host, visible: false)
        model.setListFocused(true, host: host)
        return model
    }

    private func ring(_ model: ProcessMonitorViewModel) -> Int32? { model.screen.focusedRows[host]?.pid }
    private func isOnLine(_ model: ProcessMonitorViewModel) -> Bool { model.screen.focusedMacOSLines.contains(host) }
    private func press(_ keys: ProcessListKey..., in model: ProcessMonitorViewModel) {
        for key in keys { _ = model.press(key, host: host) }
    }

    func testDownReachesTheLineAndSpaceShowsAndHides() async {
        let model = await focused([trustd, slack, figma])
        press(.down, in: model)
        XCTAssertEqual(ring(model), 20)
        var changes = 0
        let watch = model.objectWillChange.sink { _ in changes += 1 }

        press(.down, in: model)
        XCTAssertTrue(isOnLine(model))
        XCTAssertNil(ring(model), "one ring at a time")
        XCTAssertEqual(changes, 1)
        press(.down, in: model)
        XCTAssertEqual(changes, 1, "nothing is below it")
        watch.cancel()

        press(.space, in: model)
        XCTAssertEqual(model.screen.rows.map(\.id.pid), [40, 10, 20])
        XCTAssertTrue(isOnLine(model), "the next Space hides them again")
        press(.returnKey, in: model)
        XCTAssertEqual(model.screen.rows.map(\.id.pid), [10, 20])
        XCTAssertTrue(model.selection.isEmpty)

        press(.up, in: model)
        XCTAssertEqual(ring(model), 20)
        XCTAssertFalse(isOnLine(model))
    }

    func testHidingMovesTheRingLikeAFilterDoes() async {
        let model = await focused([trustd, slack, helper, figma])
        model.toggleMacOS()
        press(.up, in: model)
        XCTAssertEqual(ring(model), 40)

        model.toggleMacOS()
        XCTAssertEqual(ring(model), 10, "to the next row that is left")

        model.toggleMacOS()
        press(.right, .down, in: model)
        XCTAssertEqual(ring(model), 11)
        model.toggleMacOS()
        XCTAssertEqual(ring(model), 10, "to the branch it runs under")
    }

    func testAFilterTakesTheLineAndLeavesTheRingAboveIt() async {
        let model = await focused([trustd, slack, figma])
        press(.down, .down, in: model)
        XCTAssertTrue(isOnLine(model))

        model.query = "slack"
        XCTAssertFalse(isOnLine(model))
        XCTAssertEqual(ring(model), 10)

        press(.space, in: model)
        XCTAssertEqual(model.selection, [slack.id], "keys act on the row again")
    }

    func testKeysOnTheLineNeverReachARow() async {
        let model = await focused([trustd, slack, figma])
        press(.down, .down, .commandDelete, .left, .right, in: model)
        XCTAssertFalse(model.isAsking)
        XCTAssertTrue(model.selection.isEmpty)
        XCTAssertFalse(model.press(.escape, host: host), "left to the page")

        model.toggleSelection(slack.id)
        press(.commandDelete, in: model)
        XCTAssertEqual(model.quitRequest?.targets.map(\.name), ["Slack"], "the ticks, as from any row")

        press(.space, in: model)
        XCTAssertTrue(model.isAsking)
        XCTAssertEqual(model.screen.macOSLine?.isShown, false)
        press(.returnKey, in: model)
        XCTAssertFalse(model.isAsking, "Return is Cancel")
        XCTAssertEqual(model.screen.macOSLine?.isShown, false)
    }

    func testTheKeyboardComesBackToTheLine() async {
        let model = await focused([trustd, slack])
        press(.down, in: model)
        model.setListFocused(false, host: host)
        XCTAssertFalse(isOnLine(model))

        model.setListFocused(true, host: host)
        XCTAssertTrue(isOnLine(model))
    }

    func testTheLineIsReachedWhenItIsAllThereIs() async {
        let model = await focused([trustd])
        XCTAssertTrue(model.screen.rows.isEmpty)
        XCTAssertNil(model.screen.emptyText)
        XCTAssertTrue(isOnLine(model))

        press(.space, .up, in: model)
        XCTAssertEqual(ring(model), 40)
    }
}
