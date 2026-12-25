import Combine
import XCTest
import PareCore
@testable import PareApp

/// The flow behind the Smart Scan clean screen, on a coordinator whose engine works in a temp folder.
@MainActor
final class CleanTaskModelTests: XCTestCase {

    private var fx: CleanTaskFixture!

    override func setUp() async throws {
        fx = try CleanTaskFixture(name: "CleanTaskModelTests")
    }

    override func tearDown() async throws {
        fx.hermetic.remove()
    }

    private func makeModels(_ names: [String] = ["one", "two"], engine: CleanupEngine? = nil) throws -> CleanTaskFixture.Models {
        try fx.makeModels(names, engine: engine)
    }

    private func sorted(_ review: CleanReview?) -> [String] { fx.sorted(review) }
    private func sorted(_ files: [URL]) -> [String] { fx.sorted(files) }
    private func exists(_ file: URL) -> Bool { fx.exists(file) }
    private func cleanedPaths() throws -> [String] { try fx.cleanedPaths() }

    // MARK: - Review

    func testOpeningFreezesTheSelectionAndStartsNothing() throws {
        let models = try makeModels()
        let log = TaskStatusLog(models.flow)
        XCTAssertNil(models.flow.phase)

        XCTAssertTrue(models.flow.open())

        XCTAssertEqual(sorted(models.flow.review), sorted(models.files))
        XCTAssertEqual(log.all, [nil, CleanTaskText.reviewStatus()])
        XCTAssertNil(models.flow.waitingFor)
        XCTAssertEqual(models.cleanup.state, .idle)
        XCTAssertNil(models.cleanup.pending, "No sheet is asked for")
        XCTAssertFalse(models.flow.open(), "One Review at a time")
    }

    func testNoReviewWhenACleanMayNotBeAskedFor() throws {
        let nothingTicked = try makeModels(["one"])
        nothingTicked.scan.toggleSelection(path: nothingTicked.files[0].path)
        XCTAssertEqual(nothingTicked.scan.selectedCandidatesCount, 0)
        XCTAssertFalse(nothingTicked.flow.open())

        let labelsPending = try makeModels(["two"])
        labelsPending.scan.applySnapshotLabelingCacheActivity()
        XCTAssertFalse(labelsPending.flow.open())

        let scanning = try makeModels(["three"])
        scanning.scan.applySnapshotScanning(step: 1, completed: 1, total: 36, title: "Scanning")
        XCTAssertFalse(scanning.flow.open())

        let cleaning = try makeModels(["four"])
        cleaning.cleanup.applySnapshotState(.cleaning)
        XCTAssertFalse(cleaning.flow.open())
        cleaning.cleanup.applySnapshotState(.undoing)
        XCTAssertFalse(cleaning.flow.open())

        for models in [nothingTicked, labelsPending, scanning, cleaning] { XCTAssertNil(models.flow.phase) }
    }

    func testAReviewOpensWhileAnotherTaskRunsAndWaitsToStart() throws {
        let models = try makeModels()
        models.cleanup.busyCheck = { "Uninstalling 1 of 2" }

        XCTAssertTrue(models.flow.open())
        XCTAssertEqual(models.flow.waitingFor, "Uninstalling 1 of 2")
        models.flow.start()

        XCTAssertEqual(models.flow.phase, .review, "A refused start never becomes a Result")
        XCTAssertEqual(models.cleanup.cleanSerial, 0)
        XCTAssertTrue(fx.allExist(models.files))

        models.cleanup.busyCheck = { nil }
        XCTAssertNil(models.flow.waitingFor)
        models.flow.start()
        XCTAssertEqual(models.flow.phase, .progress)
    }

    /// The task may start between the footer being drawn and the click.
    func testTheCoordinatorsOwnBusyCheckKeepsTheReviewToo() throws {
        let models = try makeModels()
        let asked = Counter()
        models.cleanup.busyCheck = {
            asked.count += 1
            return asked.count > 1 ? "Uninstalling 1 of 2" : nil
        }
        XCTAssertTrue(models.flow.open())

        models.flow.start()

        XCTAssertEqual(asked.count, 2, "Once for the footer's answer, once by the coordinator")
        XCTAssertEqual(models.flow.phase, .review)
        XCTAssertEqual(models.cleanup.state, .idle)
        XCTAssertEqual(models.flow.waitingFor, "Uninstalling 1 of 2")
        XCTAssertTrue(fx.allExist(models.files))
    }

    func testAStartThatFindsARowGoneShowsItAndWaitsForASecondClick() async throws {
        let models = try makeModels()
        XCTAssertTrue(models.flow.open())
        // Dropped from the scan without the flow being told.
        models.scan.applyExclusions(of: [models.files[0].path])
        XCTAssertEqual(models.flow.review?.findings.count, 2)

        models.flow.start()

        XCTAssertEqual(models.flow.phase, .review)
        XCTAssertEqual(sorted(models.flow.review), [models.files[1].path])
        XCTAssertEqual(models.flow.review?.leftOut.map(\.finding.path), [models.files[0].path])
        XCTAssertEqual(models.flow.review?.leftOut.map(\.reason), [.missing])
        XCTAssertEqual(models.cleanup.cleanSerial, 0)
        XCTAssertTrue(fx.allExist(models.files))

        models.flow.start()
        XCTAssertEqual(models.flow.phase, .progress)
        await waitForCleanupToFinish(models.cleanup)

        XCTAssertEqual(try cleanedPaths(), [models.files[1].path])
        XCTAssertTrue(exists(models.files[0]))
    }

    func testLabelsThatLandTakeAHotRowOutOfTheOpenReview() throws {
        let models = try makeModels()
        XCTAssertTrue(models.flow.open())

        models.scan.applyCacheActivity(
            [models.files[0].path: CacheActivityLabel(activity: .hot, newestEntryDate: Date())],
            generation: models.scan.currentScanGeneration
        )

        XCTAssertEqual(sorted(models.flow.review), [models.files[1].path])
        XCTAssertEqual(models.flow.review?.leftOut.map(\.reason), [.hot])
    }

    func testAPathExcludedWhileTheReviewIsOpenIsNamedAsExcluded() throws {
        let models = try makeModels()
        XCTAssertTrue(models.flow.open())

        models.scan.applyExclusions(of: [models.files[0].path])
        models.flow.applyExclusions(of: [models.files[0].path])

        XCTAssertEqual(sorted(models.flow.review), [models.files[1].path])
        XCTAssertEqual(models.flow.review?.leftOut.map(\.reason), [.excluded])
        models.flow.refreshReview()
        XCTAssertEqual(models.flow.review?.leftOut.count, 1, "Looking again does not name it twice")
    }

    func testAStartWaitsForTheScanAndItsLabels() throws {
        let models = try makeModels()
        XCTAssertTrue(models.flow.open())

        models.scan.applySnapshotScanning(step: 1, completed: 1, total: 36, title: "Scanning")
        XCTAssertEqual(models.flow.waitingFor, "Scanning")
        models.flow.start()
        XCTAssertEqual(models.flow.phase, .review)

        models.scan.cancelScan()
        XCTAssertEqual(models.scan.state, .success)
        models.scan.applySnapshotLabelingCacheActivity()
        XCTAssertEqual(models.flow.waitingFor, "Checking recent cache activity")
        models.flow.start()

        XCTAssertEqual(models.flow.phase, .review)
        XCTAssertEqual(models.cleanup.cleanSerial, 0)
    }

    // MARK: - A scan that lands under the open Review

    func testANewScanTakesOutWhatNowNeedsReviewAndBringsItsSizes() async throws {
        let models = try makeModels(["one", "two", "three", "four"])
        XCTAssertTrue(models.flow.open())
        let log = TaskStatusLog(models.flow)

        // As the rescan after a Disk Analyzer clean does: new results, then their labels.
        models.scan.applySnapshotResults(fx.report([
            fx.finding(models.files[0], risk: .review),
            fx.finding(models.files[1], bytes: 4_000),
            fx.finding(models.files[2], risk: .advanced),
        ]))

        let review = try XCTUnwrap(models.flow.review)
        XCTAssertEqual(sorted(review), [models.files[1].path], "Before the labels land")
        let reasons = Dictionary(
            review.leftOut.map { ($0.finding.path, $0.reason) }, uniquingKeysWith: { first, _ in first }
        )
        XCTAssertEqual(reasons[models.files[0].path], .needsReview)
        XCTAssertEqual(reasons[models.files[2].path], .sizeOnly)
        XCTAssertEqual(reasons[models.files[3].path], .missing)
        XCTAssertEqual(review.findings.map(\.sizeBytes), [4_000], "Never a size from before the last scan")
        XCTAssertEqual(review.totals.bytes, 4_000)
        XCTAssertTrue(CleanTaskText.leftOutLines(review).map(\.text).contains("1 item left out: now needs your review."))
        XCTAssertEqual(log.phases, [.review])

        models.scan.applyCacheActivity([:], generation: models.scan.currentScanGeneration)
        models.flow.start()
        await waitForCleanupToFinish(models.cleanup)

        XCTAssertEqual(try cleanedPaths(), [models.files[1].path])
        XCTAssertTrue(fx.allExist([models.files[0], models.files[2], models.files[3]]))
    }

    func testAScanThatOnlyChangesASizeKeepsEveryRow() throws {
        let models = try makeModels()
        XCTAssertTrue(models.flow.open())

        models.scan.applySnapshotResults(fx.report([
            fx.finding(models.files[0], bytes: 9_000), fx.finding(models.files[1]),
        ]))

        XCTAssertEqual(sorted(models.flow.review), sorted(models.files))
        XCTAssertEqual(models.flow.review?.totals.bytes, 9_004)
        XCTAssertEqual(models.flow.review?.leftOut.count, 0)
    }

    func testAScanFromAnotherPageIsRefusedWhileTheCleanNeedsItsRows() async throws {
        let models = try makeModels()
        XCTAssertNil(models.flow.scanRefusal)

        XCTAssertTrue(models.flow.open())
        XCTAssertEqual(models.flow.scanRefusal, "Finish or cancel the clean to scan again.")

        models.flow.start()
        XCTAssertEqual(models.flow.scanRefusal, "Pare scans again when the clean is done.")
        await waitForCleanupToFinish(models.cleanup)

        XCTAssertNil(models.flow.scanRefusal, "A Result holds no rows")
        models.flow.leaveTask()
        XCTAssertNil(models.flow.scanRefusal)
    }

    // MARK: - Clean

    func testTheEngineGetsTheFrozenRowsAndNoLaterTick() async throws {
        let models = try makeModels(["one", "two", "three"])
        models.scan.toggleSelection(path: models.files[2].path)
        XCTAssertTrue(models.flow.open())
        let frozen = sorted(models.flow.review)
        XCTAssertEqual(frozen, sorted(Array(models.files.prefix(2))))
        // Ticks changed under the open Review: one more row on, one off.
        models.scan.toggleSelection(path: models.files[2].path)
        models.scan.toggleSelection(path: models.files[0].path)
        XCTAssertNotEqual(models.scan.selectedFindingsForClean().map(\.path).sorted(), frozen)

        models.flow.start()
        await waitForCleanupToFinish(models.cleanup)

        XCTAssertEqual(try cleanedPaths(), frozen)
        XCTAssertEqual(try fx.hermetic.store.loadAll().count, 1)
        XCTAssertFalse(exists(models.files[0]))
        XCTAssertFalse(exists(models.files[1]))
        XCTAssertTrue(exists(models.files[2]), "Ticked after the freeze")
    }

    func testTheStatusFollowsReviewProgressResultAndDone() async throws {
        let models = try makeModels()
        let log = TaskStatusLog(models.flow)

        await runClean(models)

        XCTAssertEqual(models.cleanup.owner, .selected)
        let result = try XCTUnwrap(models.flow.result)
        let outcome = try XCTUnwrap(models.cleanup.lastOutcome)
        XCTAssertEqual(result.kind, .cleaned(outcome))
        XCTAssertEqual(result.reclaim, models.cleanup.lastReclaim)
        XCTAssertTrue(result.canUndo)
        XCTAssertFalse(result.historySaveFailed)
        XCTAssertNil(models.flow.waitingFor)

        models.flow.leaveTask()

        XCTAssertEqual(log.phases, [nil, .review, .progress, .result, nil])
        XCTAssertEqual(log.all[2]?.label, "Cleaning")
        XCTAssertEqual(log.all[2]?.quitNotice, "Pare is still cleaning. Quit again when it is done.")
        XCTAssertEqual(log.all[3], CleanTaskText.resultStatus(result))
        XCTAssertEqual(models.cleanup.state, .idle, "Done closes the coordinator's result as well")
    }

    func testLeavingCancelsAReviewAndIsIgnoredInProgress() async throws {
        let models = try makeModels()
        XCTAssertTrue(models.flow.open())
        models.flow.leaveTask()
        XCTAssertNil(models.flow.phase)
        XCTAssertEqual(models.cleanup.cleanSerial, 0)
        XCTAssertTrue(fx.allExist(models.files))

        XCTAssertTrue(models.flow.open())
        models.flow.start()
        models.flow.leaveTask()
        XCTAssertEqual(models.flow.phase, .progress)
        models.flow.start()
        XCTAssertEqual(models.cleanup.cleanSerial, 1, "A second click starts no second clean")

        await waitForCleanupToFinish(models.cleanup)
        XCTAssertEqual(models.flow.phase, .result)
    }

    func testAnEngineErrorIsAResultWithItsSentenceAndNoUndo() async throws {
        // The engine throws when the exclusion list can't be read; it does so before it looks at any file.
        let engine = CleanupEngine(store: fx.hermetic.store, exclusionsProvider: { nil })
        let models = try makeModels(engine: engine)

        await runClean(models)

        guard case .error(let message) = models.cleanup.state else { return XCTFail("\(models.cleanup.state)") }
        let result = try XCTUnwrap(models.flow.result)
        XCTAssertEqual(result, CleanTaskResult(kind: .failed(message)))
        XCTAssertEqual(CleanTaskText.resultNotes(result).map(\.text), [message])
        XCTAssertTrue(CleanTaskText.resultStatus(result).hasProblems)
        XCTAssertTrue(fx.allExist(models.files))
        models.flow.undo()
        XCTAssertEqual(models.flow.phase, .result)

        models.flow.leaveTask()
        XCTAssertNil(models.flow.phase)
        XCTAssertEqual(models.cleanup.state, .idle)
    }
}

@MainActor
private final class Counter {
    var count = 0
}
