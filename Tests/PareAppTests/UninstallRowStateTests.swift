import XCTest
import PareCore
@testable import PareApp

/// The task status, header and rows of Stop and Undo, state by state.
@MainActor
final class UninstallRowStateTests: XCTestCase {
    private typealias Kit = UninstallTestKit
    private typealias State = AppManagerViewModel.UninstallState

    private let names = ["Tidepool", "Lumen", "Driftwood"]

    private var batch: UninstallBatch {
        let empty = UninstallBatch(apps: names.map(Kit.app))
        return empty.items.reduce(empty) { $0.receiving(Kit.leftovers(of: $1.app), forApp: $1.id, batchID: empty.id) }
    }

    private func removed(_ name: String, undoSaveError: String? = nil) -> AppUninstallOutcome {
        let app = Kit.app(name)
        return AppUninstallOutcome(app: app, status: .finished(AppUninstallResult(
            trashed: [app.path, Kit.cachePath(name)], skipped: [], failed: [], transactionID: UUID(),
            undoSaveError: undoSaveError
        )))
    }

    private func stopped(_ name: String) -> AppUninstallOutcome {
        AppUninstallOutcome(app: Kit.app(name), status: .refused(UninstallBatchRunner.stoppedReason), wasStopped: true)
    }

    private func record(_ name: String, undo: RecordUndo? = nil) -> UninstallRecord {
        UninstallRecord(id: UUID(), appID: Kit.app(name).id, itemCount: 2, undo: undo)
    }

    private func back(_ name: String) -> RecordUndo {
        RecordUndo(restoredPaths: [Kit.app(name).path, Kit.cachePath(name)])
    }

    private func partly(_ name: String) -> RecordUndo {
        RecordUndo(
            restoredPaths: [Kit.app(name).path],
            failures: [RestoreFailure(path: Kit.cachePath(name), reason: .notInTrash)]
        )
    }

    private func rows(
        _ state: State, outcomes: [AppUninstallOutcome] = [], records: [UninstallRecord] = [], queue: [UUID] = []
    ) -> [UninstallRowState] {
        let current = batch
        let inputs = UninstallRowState.Inputs(state: state, outcomes: outcomes, records: records, undoQueue: queue)
        return current.items.map { UninstallRowState.of($0, in: current, inputs) }
    }

    // MARK: - Status

    func testUndoingIsProgressWithItsOwnWordsForQuit() {
        let all = names.map { removed($0) }
        let status = UninstallTaskText.status(batch: batch, state: .undoing, outcomes: all, records: names.map { record($0) })

        var expected = TaskStatus(destination: .apps, kind: .uninstall, phase: .progress, label: "Undoing the uninstall")
        expected.quitNotice = "Pare is still putting items back. Quit again when it is done."
        XCTAssertEqual(status, expected)
        XCTAssertEqual(
            UninstallTaskText.facts(batch: batch, state: .undoing, outcomes: all), "Putting items back from the Trash…"
        )
    }

    func testARunningUninstallKeepsTheUsualWordsForQuit() {
        let status = UninstallTaskText.status(batch: batch, state: .uninstalling, outcomes: [])
        XCTAssertNil(status?.quitNotice)
    }

    func testAFullUndoIsAResultWithoutProblems() {
        let all = names.map { removed($0) }
        let records = names.map { record($0, undo: back($0)) }
        let status = UninstallTaskText.status(batch: batch, state: .finished, outcomes: all, records: records)

        XCTAssertEqual(status, TaskStatus(destination: .apps, kind: .uninstall, phase: .result, label: "Put back 6 items"))
    }

    func testAPartialUndoIsAResultWithProblems() {
        let all = names.map { removed($0) }
        let records = [record("Tidepool", undo: back("Tidepool")), record("Lumen", undo: partly("Lumen")),
                       record("Driftwood", undo: back("Driftwood"))]
        let status = UninstallTaskText.status(batch: batch, state: .finished, outcomes: all, records: records)

        XCTAssertEqual(status?.label, "Put back 5 of 6")
        XCTAssertEqual(status?.hasProblems, true)
        XCTAssertEqual(
            UninstallTaskText.facts(batch: batch, state: .finished, outcomes: all, records: records),
            "1 item was not put back."
        )
    }

    func testAnAppThatIsBackIsNotAProblemButARefusedOneStillIs() {
        let error = AppUninstallError.appRunning("Lumen")
        let refused = AppUninstallOutcome(app: Kit.app("Lumen"), status: .refused(error.localizedDescription), refusal: error)
        let records = [record("Tidepool", undo: back("Tidepool"))]

        let alone = UninstallTaskText.status(batch: batch, state: .finished, outcomes: [removed("Tidepool")], records: records)
        XCTAssertEqual(alone?.hasProblems, false)
        let mixed = UninstallTaskText.status(
            batch: batch, state: .finished, outcomes: [removed("Tidepool"), refused], records: records
        )
        XCTAssertEqual(mixed?.hasProblems, true)
    }

    func testANewerRecordBringsTheUninstallTitleBackWithoutTheAppsPutBack() {
        let all = names.map { removed($0) }
        let records = [record("Tidepool", undo: back("Tidepool")), record("Lumen", undo: back("Lumen")), record("Driftwood")]

        let status = UninstallTaskText.status(batch: batch, state: .finished, outcomes: all, records: records)

        XCTAssertEqual(status?.label, "1 of 3 uninstalled")
    }

    func testAStoppedRunSaysSoUnderTheTitle() {
        let outcomes = [removed("Tidepool"), stopped("Lumen"), stopped("Driftwood")]
        XCTAssertEqual(UninstallTaskText.title(batch: batch, state: .finished, outcomes: outcomes), "1 of 3 uninstalled")
        XCTAssertEqual(UninstallTaskText.facts(batch: batch, state: .finished, outcomes: outcomes), "Stopped · Undo in History")
        let none = names.map { stopped($0) }
        XCTAssertEqual(UninstallTaskText.facts(batch: batch, state: .finished, outcomes: none), "Stopped · Nothing was removed")
        let status = UninstallTaskText.status(batch: batch, state: .finished, outcomes: outcomes)
        XCTAssertEqual(status?.hasProblems, true)
    }

    // MARK: - Rows

    func testReviewRowsDescribeWhatWouldHappen() {
        XCTAssertEqual(rows(.confirming), [.review, .review, .review])
    }

    func testProgressShowsDoneMovingAndWaiting() {
        let states = rows(.uninstalling, outcomes: [removed("Tidepool")])

        XCTAssertEqual(states, [.outcome, .working("Moving to Trash…"), .waiting])
        XCTAssertEqual(states.map { $0.text(undoSaveFailed: false) }, [nil, "Moving to Trash…", "Waiting"])
    }

    func testProgressShowsKeptAndFailedThroughTheOutcome() {
        let error = AppUninstallError.appRunning("Tidepool")
        let refused = AppUninstallOutcome(
            app: Kit.app("Tidepool"), status: .refused(error.localizedDescription), refusal: error
        )
        XCTAssertEqual(rows(.uninstalling, outcomes: [refused]), [.outcome, .working("Moving to Trash…"), .waiting])
    }

    func testAStoppedRunMarksTheAppsItDidNotStart() {
        let states = rows(.finished, outcomes: [removed("Tidepool"), stopped("Lumen"), stopped("Driftwood")])
        XCTAssertEqual(states, [.outcome, .stopped, .stopped])
    }

    func testAnUndoGoesNewestFirstAndShowsEachRecord() throws {
        let all = names.map { removed($0) }
        let records = [record("Tidepool"), record("Lumen"), record("Driftwood", undo: back("Driftwood"))]

        let states = rows(.undoing, outcomes: all, records: records, queue: [records[1].id, records[0].id])

        let done = try XCTUnwrap(UninstallUndoSummary([records[2]]))
        XCTAssertEqual(states, [.waiting, .working("Putting back…"), .undone(done)])
        XCTAssertEqual(states.map { $0.text(undoSaveFailed: false) }, ["Waiting", "Putting back…", "Put back"])
    }

    func testAfterAnUndoEachRowSaysWhatCameBack() {
        let all = names.map { removed($0) }
        let unreadable = RecordUndo(isUnreadable: true)
        let records = [record("Tidepool", undo: back("Tidepool")), record("Lumen", undo: partly("Lumen")),
                       record("Driftwood", undo: unreadable)]

        let texts = rows(.finished, outcomes: all, records: records).map { $0.text(undoSaveFailed: false) }

        XCTAssertEqual(texts, ["Put back", "Put back 1 of 2", "Its undo record can't be read. Try History."])
    }

    func testAnAppWhoseUndoRecordWasNotFullySavedKeepsItsHistoryHint() throws {
        let records = [record("Tidepool", undo: partly("Tidepool"))]
        let state = try XCTUnwrap(rows(.finished, outcomes: [removed("Tidepool", undoSaveError: "disk full")], records: records).first)

        XCTAssertEqual(state.text(undoSaveFailed: true), "Put back 1 of 2 · Undo could not be fully saved. See History.")
    }

    func testAnAppUninstalledAgainAfterAnUndoShowsItsNewOutcome() {
        let records = [record("Tidepool", undo: back("Tidepool")), record("Tidepool")]
        XCTAssertEqual(rows(.finished, outcomes: [removed("Tidepool")], records: records).first, .outcome)
    }

    // MARK: - Records

    func testWhatCanBeUndoneAgain() {
        let fresh = record("Tidepool")
        XCTAssertTrue(fresh.canUndo)
        XCTAssertNil(fresh.retryPaths)
        XCTAssertFalse(record("Tidepool", undo: back("Tidepool")).canUndo)
        XCTAssertFalse(record("Tidepool", undo: partly("Tidepool")).canUndo, "gone from the Trash can't be retried")
        let replaced = RecordUndo(failures: [RestoreFailure(path: Kit.cachePath("Tidepool"), reason: .replaced)])
        XCTAssertEqual(record("Tidepool", undo: replaced).retryPaths, [Kit.cachePath("Tidepool")])
        XCTAssertTrue(record("Tidepool", undo: RecordUndo(isUnreadable: true)).canUndo)
        XCTAssertNil(record("Tidepool", undo: RecordUndo(isUnreadable: true)).retryPaths)
    }

    func testNothingLeftInTheTrashEndsARecordWithoutCountingItAsFailed() {
        let done = record("Tidepool").receiving(.nothingLeft)

        XCTAssertFalse(done.canUndo)
        XCTAssertEqual(done.failedCount, 0)
        XCTAssertEqual(UninstallUndoSummary([done])?.title, "Put back 0 items")
    }

    func testNoSummaryUntilEveryRecordWasTried() {
        XCTAssertNil(UninstallUndoSummary([]))
        XCTAssertNil(UninstallUndoSummary([record("Tidepool", undo: back("Tidepool")), record("Lumen")]))
    }
}
