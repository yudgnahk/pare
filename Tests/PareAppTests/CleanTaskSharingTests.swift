import Combine
import XCTest
import PareCore
@testable import PareApp

/// Both cleans share one coordinator: each flow shows, undoes and dismisses only the clean it started.
@MainActor
final class CleanTaskSharingTests: XCTestCase {

    private var fx: CleanTaskFixture!
    private let undoingStatus: TaskStatus = {
        var status = TaskStatus(destination: .smartScan, kind: .clean, phase: .progress, label: "Undoing the last clean")
        status.quitNotice = "Pare is still restoring. Quit again when it is done."
        return status
    }()

    override func setUp() async throws {
        fx = try CleanTaskFixture(name: "CleanTaskSharingTests")
    }

    override func tearDown() async throws {
        fx.hermetic.remove()
    }

    // MARK: - Undo of this flow's clean

    func testUndoIsProgressOfTheSameTaskAndThenAResult() async throws {
        let models = try fx.makeModels()
        let log = TaskStatusLog(models.flow)
        await runClean(models)

        models.flow.undo()

        XCTAssertTrue(models.flow.isUndoing)
        XCTAssertEqual(log.all.count, 5)
        XCTAssertEqual(log.all[4], undoingStatus)
        models.flow.leaveTask()
        XCTAssertEqual(models.flow.phase, .progress, "An Undo in Progress can't be left")
        await waitForUndoToFinish(models.cleanup)

        let result = try XCTUnwrap(models.flow.result)
        XCTAssertEqual(result.kind, .undone(restored: 2, failed: 0, report: models.cleanup.undoReport))
        XCTAssertNotNil(models.cleanup.undoReport)
        XCTAssertFalse(result.canUndo)
        XCTAssertFalse(CleanTaskText.resultStatus(result).hasProblems)
        XCTAssertTrue(fx.allExist(models.files))
        XCTAssertEqual(log.phases, [nil, .review, .progress, .result, .progress, .result])

        models.flow.leaveTask()
        XCTAssertNil(models.flow.phase)
        XCTAssertEqual(models.cleanup.state, .idle)
    }

    func testAnUndoThatLeavesAnItemSaysWhyAndCanBeTriedAgain() async throws {
        let models = try fx.makeModels()
        await runClean(models)
        // A new copy at the old place: restore never overwrites.
        try Data("new".utf8).write(to: models.files[1])

        models.flow.undo()
        await waitForUndoToFinish(models.cleanup)

        let partly = try XCTUnwrap(models.flow.result)
        XCTAssertEqual(partly.kind, .undone(restored: 1, failed: 1, report: models.cleanup.undoReport))
        XCTAssertTrue(partly.canUndo, "Try Again is offered")
        XCTAssertTrue(CleanTaskText.resultStatus(partly).hasProblems)
        XCTAssertEqual(
            CleanTaskText.resultNotes(partly).map(\.text),
            ["blob.bin: A new copy is already there. The old one stays in the Trash."]
        )
        XCTAssertEqual(try String(contentsOf: models.files[1], encoding: .utf8), "new")

        try FileManager.default.removeItem(at: models.files[1])
        models.flow.undo()
        XCTAssertTrue(models.flow.isUndoing)
        await waitForUndoToFinish(models.cleanup)

        let whole = try XCTUnwrap(models.flow.result)
        XCTAssertEqual(whole.kind, .undone(restored: 1, failed: 0, report: models.cleanup.undoReport))
        XCTAssertFalse(whole.canUndo)
        XCTAssertEqual(try String(contentsOf: models.files[1], encoding: .utf8), "test")
    }

    func testAnUndoWaitsForATaskInProgress() async throws {
        let models = try fx.makeModels()
        await runClean(models)
        models.cleanup.busyCheck = { "Uninstalling 1 of 2" }

        models.flow.undo()

        XCTAssertEqual(models.flow.phase, .result)
        XCTAssertEqual(models.flow.waitingFor, "Uninstalling 1 of 2")
        XCTAssertFalse(models.files.contains { fx.exists($0) })

        models.cleanup.busyCheck = { nil }
        models.flow.undo()
        XCTAssertTrue(models.flow.isUndoing)
        await waitForUndoToFinish(models.cleanup)
        XCTAssertTrue(fx.allExist(models.files))
    }

    /// The coordinator's state closing elsewhere does not take this Result or its Undo with it.
    func testTheResultAndItsUndoOutliveADismissElsewhere() async throws {
        let models = try fx.makeModels()
        await runClean(models)
        let result = try XCTUnwrap(models.flow.result)

        models.cleanup.dismissResult()

        XCTAssertEqual(models.flow.result, result)
        models.flow.undo()
        XCTAssertTrue(models.flow.isUndoing, "The coordinator still holds this clean's transaction")
        await waitForUndoToFinish(models.cleanup)
        XCTAssertTrue(fx.allExist(models.files))
    }

    // MARK: - The other page's clean

    func testATrayCleanAndItsUndoNeverShowHere() async throws {
        let models = try fx.makeModels()
        let log = TaskStatusLog(models.flow)

        let tray = try fx.startTrayClean(models.cleanup)
        XCTAssertNil(models.flow.phase)
        await waitForCleanupToFinish(models.cleanup)
        XCTAssertFalse(fx.exists(tray))
        XCTAssertEqual(models.cleanup.owner, .diskReview)

        models.flow.undo()
        XCTAssertEqual(models.cleanup.state, .done(bytesFreed: 4, skippedCount: 0), "Not this flow's to undo")
        models.flow.leaveTask()
        XCTAssertEqual(models.cleanup.state, .done(bytesFreed: 4, skippedCount: 0), "Not this flow's to close")

        models.cleanup.undoLastCleanup()
        await waitForUndoToFinish(models.cleanup)

        XCTAssertTrue(fx.exists(tray))
        XCTAssertNil(models.flow.phase)
        XCTAssertEqual(log.all, [nil])
        XCTAssertTrue(fx.allExist(models.files))
    }

    /// A clean that did not start from this flow's Review is never its own.
    func testACleanConfirmedWithoutThisFlowNeverShowsHere() async throws {
        let models = try fx.makeModels()
        let log = TaskStatusLog(models.flow)
        let other = try fx.hermetic.makeFile(named: "sheet.bin")

        models.cleanup.confirm(.selected, findings: [fx.finding(other)])
        await waitForCleanupToFinish(models.cleanup)

        XCTAssertEqual(models.cleanup.owner, .selected)
        XCTAssertNil(models.flow.phase)
        XCTAssertNil(models.flow.ownedSerial)
        XCTAssertEqual(log.all, [nil])
    }

    func testATrayCleanUnderAnOpenReviewOnlyMakesTheStartWait() async throws {
        let models = try fx.makeModels()
        let log = TaskStatusLog(models.flow)
        XCTAssertTrue(models.flow.open())

        let tray = try fx.startTrayClean(models.cleanup)
        XCTAssertEqual(models.flow.waitingFor, "Cleaning")
        models.flow.start()
        XCTAssertEqual(models.cleanup.cleanSerial, 1, "No second clean")
        await waitForCleanupToFinish(models.cleanup)

        XCTAssertEqual(try fx.cleanedPaths(), [tray.path])
        XCTAssertNil(models.flow.waitingFor)
        models.cleanup.undoLastCleanup()
        XCTAssertEqual(models.flow.waitingFor, "Undoing the last clean")
        await waitForUndoToFinish(models.cleanup)

        XCTAssertEqual(log.all, [nil, CleanTaskText.reviewStatus()])
        models.flow.leaveTask()
        XCTAssertNil(models.flow.phase)
        XCTAssertEqual(models.cleanup.state, .undone(restoredCount: 1, failedCount: 0), "Cancel closes only the Review")
    }

    func testATrayCleanUnderThisResultTakesOnlyItsUndo() async throws {
        let models = try fx.makeModels()
        let log = TaskStatusLog(models.flow)
        await runClean(models)
        let mine = try XCTUnwrap(models.flow.result)
        XCTAssertTrue(mine.canUndo)
        var kept = mine
        kept.canUndo = false

        let tray = try fx.startTrayClean(models.cleanup)

        XCTAssertEqual(models.flow.result, kept, "Readable as before, without Undo")
        XCTAssertNil(models.flow.ownedSerial)
        await waitForCleanupToFinish(models.cleanup)
        XCTAssertEqual(models.flow.result, kept)
        XCTAssertTrue(models.cleanup.canUndo, "The coordinator now holds the tray's transaction")

        models.flow.undo()
        XCTAssertFalse(models.cleanup.isUndoing, "Never another clean's transaction")

        models.cleanup.undoLastCleanup()
        await waitForUndoToFinish(models.cleanup)
        XCTAssertTrue(fx.exists(tray))
        XCTAssertFalse(models.files.contains { fx.exists($0) }, "This flow's clean was not restored")
        XCTAssertEqual(models.flow.result, kept)

        models.flow.leaveTask()

        XCTAssertNil(models.flow.phase)
        XCTAssertEqual(models.cleanup.state, .undone(restoredCount: 1, failedCount: 0), "The tray's result stays")
        XCTAssertEqual(log.phases, [nil, .review, .progress, .result, nil])
    }

    // MARK: - The other direction: the tray's flow beside a Smart Scan clean

    func testASmartScanCleanAndItsUndoNeverShowOnTheTraysScreen() async throws {
        let tray = try fx.makeTrayModels()
        let log = TaskStatusLog(tray.flow)
        let other = try fx.hermetic.makeFile(named: "selected.bin")

        tray.cleanup.confirm(.selected, findings: [fx.finding(other)])
        XCTAssertNil(tray.flow.phase)
        await waitForCleanupToFinish(tray.cleanup)
        XCTAssertFalse(fx.exists(other))

        tray.flow.undo()
        XCTAssertEqual(tray.cleanup.state, .done(bytesFreed: 4, skippedCount: 0), "Not this flow's to undo")
        tray.flow.leaveTask()
        XCTAssertEqual(tray.cleanup.state, .done(bytesFreed: 4, skippedCount: 0), "Not this flow's to close")

        tray.cleanup.undoLastCleanup()
        await waitForUndoToFinish(tray.cleanup)

        XCTAssertTrue(fx.exists(other))
        XCTAssertNil(tray.flow.phase)
        XCTAssertEqual(log.all, [nil])
        XCTAssertEqual(fx.trayPaths(tray), fx.sorted(tray.files))
    }

    func testASmartScanCleanUnderTheTraysResultTakesOnlyItsUndo() async throws {
        let tray = try fx.makeTrayModels()
        let log = TaskStatusLog(tray.flow)
        await runClean(tray)
        let mine = try XCTUnwrap(tray.flow.result)
        XCTAssertTrue(mine.canUndo)
        var kept = mine
        kept.canUndo = false
        let other = try fx.hermetic.makeFile(named: "selected.bin")

        tray.cleanup.confirm(.selected, findings: [fx.finding(other)])

        XCTAssertEqual(tray.flow.result, kept, "Readable as before, without Undo")
        XCTAssertNil(tray.flow.ownedSerial)
        await waitForCleanupToFinish(tray.cleanup)
        XCTAssertEqual(tray.flow.result, kept)

        tray.flow.undo()
        XCTAssertFalse(tray.cleanup.isUndoing, "Never another clean's transaction")
        tray.cleanup.undoLastCleanup()
        await waitForUndoToFinish(tray.cleanup)
        XCTAssertTrue(fx.exists(other))
        XCTAssertFalse(tray.files.contains { fx.exists($0) }, "The tray's clean was not restored")

        tray.flow.leaveTask()

        XCTAssertNil(tray.flow.phase)
        XCTAssertEqual(tray.cleanup.state, .undone(restoredCount: 1, failedCount: 0), "The other clean's result stays")
        XCTAssertEqual(log.phases, [nil, .review, .progress, .result, nil])
    }

    /// Both flows on the one coordinator and the one scan, as the store builds them.
    func testWithBothReviewsOpenOnlyOneCleanRunsAndOnlyItsFlowShowsIt() async throws {
        let tray = try fx.makeTrayModels(["one", "two", "three"], inTray: 1)
        let selected = CleanTaskModel(cleanup: tray.cleanup, scan: tray.scan)
        let trayLog = TaskStatusLog(tray.flow)
        let selectedLog = TaskStatusLog(selected)
        XCTAssertTrue(tray.flow.open())
        XCTAssertTrue(selected.open())

        tray.flow.start()
        XCTAssertEqual(selected.waitingFor, "Cleaning")
        selected.start()
        XCTAssertEqual(tray.cleanup.cleanSerial, 1, "One clean at a time")
        await waitForCleanupToFinish(tray.cleanup)

        XCTAssertEqual(try fx.cleanedPaths(), [tray.files[0].path], "Exactly the tray's frozen list")
        XCTAssertEqual(tray.cleanup.owner, .diskReview)
        XCTAssertEqual(selectedLog.phases, [nil, .review], "The other page's Review never becomes a Result")
        XCTAssertNil(selected.ownedSerial)

        selected.leaveTask()

        XCTAssertNil(selected.phase)
        XCTAssertEqual(tray.flow.phase, .result, "Cancel there closes nothing here")
        XCTAssertEqual(tray.cleanup.state, .done(bytesFreed: 4, skippedCount: 0))
        XCTAssertEqual(trayLog.phases, [nil, .review, .progress, .result])
    }
}
