import Combine
import XCTest
import PareCore
@testable import PareApp

/// The Disk Analyzer tray's clean on its task screen: the tray against the latest scan, frozen, then exactly that list.
@MainActor
final class TrayCleanTaskTests: XCTestCase {

    private var fx: CleanTaskFixture!
    private let openFiles = OpenFilesStub()
    private let hot = CacheActivityLabel(activity: .hot, newestEntryDate: Date())

    override func setUp() async throws {
        fx = try CleanTaskFixture(name: "TrayCleanTaskTests")
    }

    override func tearDown() async throws {
        fx.hermetic.remove()
    }

    /// A newer scan, as its results and then its labels land.
    private func landScan(_ findings: [ScanFinding], in models: CleanTaskFixture.TrayModels, hot paths: [String] = []) {
        models.scan.applySnapshotResults(fx.report(findings))
        models.scan.applyCacheActivity(
            Dictionary(paths.map { ($0, hot) }, uniquingKeysWith: { first, _ in first }),
            generation: models.scan.currentScanGeneration
        )
    }

    private func reasons(_ models: CleanTaskFixture.TrayModels) -> [CleanReview.LeftOutReason] {
        models.flow.review?.leftOut.map(\.reason) ?? []
    }

    // MARK: - Opening

    func testOpeningFreezesTheTrayAndStartsNothing() throws {
        let models = try fx.makeTrayModels()
        let log = TaskStatusLog(models.flow)

        XCTAssertTrue(models.flow.open())

        let status = TaskStatus(destination: .disk, kind: .diskReview, phase: .review, label: "Review & Clean")
        XCTAssertEqual(fx.sorted(models.flow.review), fx.sorted(models.files))
        XCTAssertEqual(models.flow.review?.owner, .diskReview)
        XCTAssertEqual(log.all, [nil, status])
        XCTAssertNil(models.flow.waitingFor)
        XCTAssertEqual(models.cleanup.state, .idle)
        XCTAssertEqual(models.cleanup.cleanSerial, 0)
        XCTAssertFalse(models.flow.open(), "One Review at a time")
    }

    func testAnEmptyTrayOpensNothing() throws {
        let models = try fx.makeTrayModels(inTray: 0)

        XCTAssertFalse(models.flow.open())
        XCTAssertNil(models.flow.phase)
    }

    func testCancelLeavesTheTrayAsItWas() throws {
        let models = try fx.makeTrayModels()
        XCTAssertTrue(models.flow.open())

        models.flow.leaveTask()

        XCTAssertNil(models.flow.phase)
        XCTAssertEqual(models.cleanup.state, .idle)
        XCTAssertEqual(fx.trayPaths(models), fx.sorted(models.files))
        XCTAssertTrue(fx.allExist(models.files))
    }

    /// Smart Scan's findings are stale mid-scan, and a clean would cancel that scan.
    func testNoReviewOpensWhileASmartScanRunsOrItsLabelsArePending() throws {
        let models = try fx.makeTrayModels()

        models.scan.applySnapshotScanning(step: 1, completed: 1, total: 36, title: "Scanning")
        XCTAssertEqual(models.disk.reviewCleanupBlockedReason, "Wait for Smart Scan to finish before cleaning.")
        XCTAssertFalse(models.flow.open())

        models.scan.cancelScan()
        XCTAssertEqual(models.scan.state, .success)
        models.scan.applySnapshotLabelingCacheActivity()
        XCTAssertEqual(models.disk.reviewCleanupBlockedReason, "Wait for Smart Scan to finish before cleaning.")
        XCTAssertFalse(models.flow.open())

        models.scan.applyCacheActivity([:], generation: models.scan.currentScanGeneration)
        XCTAssertNil(models.disk.reviewCleanupBlockedReason)
        XCTAssertTrue(models.flow.open())
    }

    func testNoReviewOpensWhileACleanOrAnUndoRuns() throws {
        let models = try fx.makeTrayModels()

        models.cleanup.applySnapshotState(.cleaning)
        XCTAssertFalse(models.flow.open())
        models.cleanup.applySnapshotState(.undoing)
        XCTAssertFalse(models.flow.open())
        models.cleanup.applySnapshotState(.idle)
        XCTAssertTrue(models.flow.open())
    }

    // MARK: - The tray against the latest scan

    func testAFindingGoneFromTheScanAtOpeningIsNamedAndLeavesTheTray() throws {
        let models = try fx.makeTrayModels()
        landScan([fx.finding(models.files[0])], in: models)

        XCTAssertTrue(models.flow.open())

        XCTAssertEqual(fx.sorted(models.flow.review), [models.files[0].path])
        XCTAssertEqual(models.flow.review?.leftOut.map(\.finding.path), [models.files[1].path])
        XCTAssertEqual(reasons(models), [.missing])
        XCTAssertEqual(fx.trayPaths(models), [models.files[0].path])
    }

    func testATrayWhoseFindingsAreAllGoneOpensAReviewThatOnlySaysSo() throws {
        let models = try fx.makeTrayModels()
        landScan([], in: models)

        XCTAssertTrue(models.flow.open())

        let review = try XCTUnwrap(models.flow.review)
        XCTAssertTrue(review.isEmpty)
        XCTAssertEqual(reasons(models), [.missing, .missing])
        XCTAssertEqual(CleanTaskText.reviewHeader(review).facts, "Nothing left to clean.")
        XCTAssertNil(CleanTaskText.reviewFooter(review, waitingFor: nil, confirm: {}).primary)
        XCTAssertEqual(models.disk.reviewTrayCount, 0)

        models.flow.start()
        XCTAssertEqual(models.cleanup.cleanSerial, 0)
        models.flow.leaveTask()
        XCTAssertNil(models.flow.phase)
    }

    func testAFindingThatIsSizeOnlyNowIsNamedAndLeavesTheTray() throws {
        let models = try fx.makeTrayModels()
        landScan([fx.finding(models.files[0]), fx.finding(models.files[1], risk: .advanced)], in: models)

        XCTAssertTrue(models.flow.open())

        XCTAssertEqual(fx.sorted(models.flow.review), [models.files[0].path])
        XCTAssertEqual(reasons(models), [.sizeOnly])
        XCTAssertEqual(fx.trayPaths(models), [models.files[0].path])
    }

    /// The rescan after a Smart Scan clean can land under the open Review.
    func testAScanThatLandsUnderTheReviewTakesOutWhatItNoLongerLists() throws {
        let models = try fx.makeTrayModels()
        XCTAssertTrue(models.flow.open())

        landScan([fx.finding(models.files[1], bytes: 9)], in: models)

        let review = try XCTUnwrap(models.flow.review)
        XCTAssertEqual(review.findings.map(\.path), [models.files[1].path])
        XCTAssertEqual(review.findings.map(\.sizeBytes), [9], "No total is older than the scan")
        XCTAssertEqual(reasons(models), [.missing])
        XCTAssertEqual(fx.trayPaths(models), [models.files[1].path])
        XCTAssertEqual(models.flow.phase, .review)
    }

    func testAFindingThatNeedsReviewNowIsLeftOutAndStaysInTheTray() throws {
        let models = try fx.makeTrayModels()
        XCTAssertTrue(models.flow.open())

        landScan([fx.finding(models.files[0]), fx.finding(models.files[1], risk: .review)], in: models)

        XCTAssertEqual(fx.sorted(models.flow.review), [models.files[0].path])
        XCTAssertEqual(reasons(models), [.needsReview])
        XCTAssertEqual(fx.trayPaths(models), fx.sorted(models.files))
        XCTAssertEqual(models.disk.reviewTrayReviewRiskCount, 1, "The tray shows it as Review from now on")
    }

    func testAnExclusionMadeUnderTheReviewIsNamedAsOne() throws {
        let models = try fx.makeTrayModels()
        XCTAssertTrue(models.flow.open())
        let excluded = models.files[0].path

        // As the store wires it: the scan drops the rows, then tells every open Review.
        models.scan.applyExclusions(of: [excluded])
        models.flow.applyExclusions(of: [excluded])

        XCTAssertEqual(fx.sorted(models.flow.review), [models.files[1].path])
        XCTAssertEqual(reasons(models), [.excluded])
        XCTAssertEqual(fx.trayPaths(models), [models.files[1].path])
    }

    // MARK: - Possible only copies

    func testAnOnlyCopyTheUserPutInTheTrayStaysAndIsWarnedAboutByName() throws {
        let models = try fx.makeTrayModels(inTray: 0)
        let backup = fx.finding(models.files[1], risk: .review, annotations: [.onlyDeviceBackup])
        landScan([fx.finding(models.files[0]), backup], in: models)
        models.files.forEach { models.disk.addToReview(fx.entry($0)) }

        XCTAssertTrue(models.flow.open())

        let review = try XCTUnwrap(models.flow.review)
        XCTAssertEqual(fx.sorted(review), fx.sorted(models.files))
        XCTAssertEqual(review.onlyCopies.map(\.path), [models.files[1].path])
        XCTAssertEqual(CleanTaskText.reviewWarnings(review), ["Test"], "A backup's reason names its device")
        XCTAssertTrue(review.leftOut.isEmpty)

        landScan([fx.finding(models.files[0]), backup], in: models)
        XCTAssertEqual(fx.sorted(models.flow.review), fx.sorted(models.files), "Known at the freeze, so it stays")
    }

    /// A scan finds, while the Review is open, that the backup is now the last one.
    func testAFindingThatBecameAnOnlyCopyUnderTheReviewIsLeftOutAndStaysInTheTray() async throws {
        let models = try fx.makeTrayModels(inTray: 0)
        landScan([fx.finding(models.files[0]), fx.finding(models.files[1], risk: .review)], in: models)
        models.files.forEach { models.disk.addToReview(fx.entry($0)) }
        XCTAssertTrue(models.flow.open())

        landScan(
            [fx.finding(models.files[0]), fx.finding(models.files[1], risk: .review, annotations: [.onlyDeviceBackup])],
            in: models
        )

        let review = try XCTUnwrap(models.flow.review)
        XCTAssertEqual(fx.sorted(review), [models.files[0].path])
        XCTAssertEqual(reasons(models), [.onlyCopy])
        XCTAssertEqual(CleanTaskText.leftOutLines(review).map(\.text), ["1 item left out: may be your only copy."])
        XCTAssertEqual(fx.trayPaths(models), fx.sorted(models.files))
        XCTAssertEqual(models.disk.reviewTrayFindings.first?.mayBeOnlyCopy, true, "Now with its warning")

        models.flow.start()
        await waitForCleanupToFinish(models.cleanup)

        XCTAssertEqual(try fx.cleanedPaths(), [models.files[0].path])
        XCTAssertTrue(fx.exists(models.files[1]))
        XCTAssertEqual(fx.trayPaths(models), [models.files[1].path])
    }

    // MARK: - Recent writes

    func testARowThatWasHotWhenTheReviewOpenedStaysWithItsNote() throws {
        let models = try fx.makeTrayModels()
        landScan(models.files.map { fx.finding($0) }, in: models, hot: [models.files[0].path])

        XCTAssertTrue(models.flow.open())

        let review = try XCTUnwrap(models.flow.review)
        XCTAssertEqual(fx.sorted(review), fx.sorted(models.files), "The user put it there by hand")
        let row = try XCTUnwrap(review.groups.flatMap(\.rows).first { $0.folderPath == models.files[0].path })
        XCTAssertTrue(row.isHot)
        XCTAssertEqual(CleanTaskText.rowNote(row), "Written to recently")
        XCTAssertTrue(review.leftOut.isEmpty)
    }

    func testARowThatTurnedHotUnderTheReviewIsLeftOutAndStaysInTheTray() throws {
        let models = try fx.makeTrayModels()
        XCTAssertTrue(models.flow.open())

        models.scan.applyCacheActivity([models.files[0].path: hot], generation: models.scan.currentScanGeneration)

        XCTAssertEqual(fx.sorted(models.flow.review), [models.files[1].path])
        XCTAssertEqual(reasons(models), [.hot])
        XCTAssertEqual(fx.trayPaths(models), fx.sorted(models.files))
    }

    // MARK: - Starting

    func testStartHandsTheEngineExactlyTheFrozenListAsTheTraysClean() async throws {
        let models = try fx.makeTrayModels(["one", "two", "three"], inTray: 2)
        let log = TaskStatusLog(models.flow)
        XCTAssertTrue(models.flow.open())
        // Added after the freeze: not in this clean.
        models.disk.addToReview(fx.entry(models.files[2]))

        models.flow.start()

        XCTAssertEqual(models.cleanup.owner, .diskReview)
        XCTAssertEqual(models.flow.ownedSerial, 1)
        XCTAssertEqual(log.all.last, CleanTaskModel.status(of: .cleaning, owner: .diskReview))
        XCTAssertEqual(log.all.last??.destination, .disk)
        XCTAssertEqual(log.all.last??.quitNotice, "Pare is still cleaning. Quit again when it is done.")
        models.flow.leaveTask()
        XCTAssertEqual(models.flow.phase, .progress, "A clean in Progress can't be left")
        await waitForCleanupToFinish(models.cleanup)

        XCTAssertEqual(try fx.cleanedPaths(), fx.sorted(Array(models.files.prefix(2))))
        XCTAssertTrue(fx.exists(models.files[2]))
        let result = try XCTUnwrap(models.flow.result)
        XCTAssertEqual(result.kind, .cleaned(try XCTUnwrap(models.cleanup.lastOutcome)))
        XCTAssertTrue(result.canUndo)
        XCTAssertEqual(CleanTaskText.resultHeader(result, owner: models.flow.owner).backTitle, "Disk Analyzer")
        XCTAssertEqual(fx.trayPaths(models), [models.files[2].path], "What was cleaned leaves the tray")
        XCTAssertEqual(log.phases, [nil, .review, .progress, .result])

        models.flow.leaveTask()
        XCTAssertNil(models.flow.phase)
        XCTAssertEqual(models.cleanup.state, .idle)
    }

    /// A scan started after the Review opened keeps the clean waiting; the Review stays.
    func testAScanStartedUnderTheReviewKeepsTheStartWaiting() throws {
        let models = try fx.makeTrayModels()
        XCTAssertTrue(models.flow.open())

        models.scan.applySnapshotScanning(step: 1, completed: 1, total: 36, title: "Scanning")
        XCTAssertEqual(models.flow.waitingFor, "Scanning")
        XCTAssertEqual(models.flow.waitingNote, "Wait for Smart Scan to finish before cleaning.")
        models.flow.start()

        XCTAssertEqual(models.flow.phase, .review)
        XCTAssertEqual(models.cleanup.cleanSerial, 0)
        XCTAssertEqual(fx.sorted(models.flow.review), fx.sorted(models.files), "Nothing is compared mid-scan")
        XCTAssertEqual(models.disk.reviewTrayCount, 2)

        models.scan.cancelScan()
        models.scan.applySnapshotLabelingCacheActivity()
        XCTAssertEqual(models.flow.waitingFor, "Checking recent cache activity")
        XCTAssertEqual(models.flow.waitingNote, "Waiting for “Checking recent cache activity”.")
        models.flow.start()
        XCTAssertEqual(models.cleanup.cleanSerial, 0)
    }

    func testAStartWaitsForATaskInProgressAndKeepsTheReview() async throws {
        let models = try fx.makeTrayModels()
        XCTAssertTrue(models.flow.open())
        models.cleanup.busyCheck = { "Uninstalling 1 of 2" }

        models.flow.start()

        XCTAssertEqual(models.flow.phase, .review)
        XCTAssertEqual(models.flow.waitingFor, "Uninstalling 1 of 2")
        XCTAssertEqual(models.flow.waitingNote, "Waiting for “Uninstalling 1 of 2”.")
        XCTAssertTrue(fx.allExist(models.files))

        models.cleanup.busyCheck = { nil }
        models.flow.start()
        XCTAssertEqual(models.flow.phase, .progress)
        await waitForCleanupToFinish(models.cleanup)
    }

    /// The Smart Scan clean took a row of the tray; its rescan has not landed, so the old scan still lists the row.
    func testARowAnotherCleanTookIsNotSentAgain() async throws {
        let models = try fx.makeTrayModels()
        XCTAssertTrue(models.flow.open())
        models.cleanup.confirm(.selected, findings: [fx.finding(models.files[0])])
        XCTAssertEqual(models.flow.waitingFor, "Cleaning")
        await waitForCleanupToFinish(models.cleanup)
        XCTAssertEqual(fx.trayPaths(models), [models.files[1].path])

        models.flow.start()

        XCTAssertEqual(models.cleanup.cleanSerial, 1, "The Review shows what left before anything starts")
        XCTAssertEqual(fx.sorted(models.flow.review), [models.files[1].path])
        XCTAssertEqual(reasons(models), [.missing])

        models.flow.start()
        await waitForCleanupToFinish(models.cleanup)
        XCTAssertEqual(try fx.cleanedPaths(), fx.sorted(models.files))
    }

    // MARK: - Result

    /// Kept items stay in the tray, where Review & Clean is the second try; a bulk Clean the Rest would drop held picks.
    func testWhatTheCleanKeptStaysInTheTrayAndNoCleanTheRestIsOffered() async throws {
        let models = try fx.makeTrayModels(engine: fx.hermetic.makeEngine(openFiles: openFiles))
        openFiles.hold([models.files[0]])

        await runClean(models)

        let result = try XCTUnwrap(models.flow.result)
        XCTAssertEqual(result.kept.map(\.path), [models.files[0].path])
        XCTAssertTrue(CleanTaskText.resultStatus(result, owner: .diskReview).hasProblems)
        XCTAssertFalse(CleanTaskText.resultKept(result).isEmpty, "The reason is said")
        landScan([fx.finding(models.files[0])], in: models)
        XCTAssertNil(models.flow.restOffer)
        XCTAssertEqual(fx.trayPaths(models), [models.files[0].path])
        XCTAssertTrue(fx.exists(models.files[0]))
    }

    func testUndoIsProgressOfTheSameTaskAndBringsTheFilesBack() async throws {
        let models = try fx.makeTrayModels()
        let log = TaskStatusLog(models.flow)
        await runClean(models)

        models.flow.undo()

        XCTAssertTrue(models.flow.isUndoing)
        XCTAssertEqual(log.all.last??.kind, .diskReview)
        XCTAssertEqual(log.all.last??.quitNotice, "Pare is still restoring. Quit again when it is done.")
        await waitForUndoToFinish(models.cleanup)

        let result = try XCTUnwrap(models.flow.result)
        XCTAssertEqual(result.kind, .undone(restored: 2, failed: 0, report: models.cleanup.undoReport))
        XCTAssertTrue(fx.allExist(models.files))
        XCTAssertEqual(log.phases, [nil, .review, .progress, .result, .progress, .result])

        models.flow.leaveTask()
        XCTAssertNil(models.flow.phase)
        XCTAssertEqual(models.cleanup.state, .idle)
    }
}
